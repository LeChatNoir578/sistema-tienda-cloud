"""Registro de cobros: folio, corte local, inventario y movimientos."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import HTTPException, status
from pymongo import ReturnDocument

from .database import get_db
from .dependencies import object_id_or_400
from .models import Deduccion, FacturaItem
from .tz import etiquetas_fecha

logger = logging.getLogger("sistema_tienda.ventas")


def _redondear(valor: float) -> float:
    return round(float(valor or 0), 2)


async def _siguiente_folio(dia_str: str, tienda_id: str) -> str:
    """Genera un folio consecutivo por negocio y día: V-AAAAMMDD-001."""
    clave = f"{tienda_id}:venta-{dia_str}"
    documento = await get_db().contadores.find_one_and_update(
        {"_id": clave},
        {"$inc": {"secuencia": 1}},
        upsert=True,
        return_document=ReturnDocument.AFTER,
    )
    secuencia = int(documento.get("secuencia", 1)) if documento else 1
    return f"V-{dia_str.replace('-', '')}-{secuencia:03d}"


def _items_para_guardar(items: list[FacturaItem]) -> list[dict[str, Any]]:
    resultado: list[dict[str, Any]] = []
    for item in items:
        precio = _redondear(item.precio_unitario)
        resultado.append(
            {
                "producto_id": item.producto_id,
                "codigo_barras": item.codigo_barras,
                "nombre": item.nombre,
                "cantidad": item.cantidad,
                "precio_unitario": precio,
                "subtotal": _redondear(item.cantidad * precio),
                "is_free_item": bool(item.is_free_item),
                "peso_kg": (
                    _redondear(item.peso_kg) if item.peso_kg is not None else None
                ),
            }
        )
    return resultado


async def registrar_cobro(
    items: list[FacturaItem],
    usuario_id: str,
    tienda_id: str,
    monto_recibido: Optional[float] = None,
    deductions: Optional[list[Deduccion]] = None,
    entry_method: str = "scanner",
    created_by: str = "",
    created_by_role: str = "",
    client_tx_id: Optional[str] = None,
    order_type: Optional[str] = None,
) -> dict[str, Any]:
    """Descuenta stock y guarda la cuenta completa en ``ventas_cuentas``.

    El ``total`` guardado ya incluye las restas aplicadas y nunca queda en
    negativo, de modo que los cortes y reportes usan la cifra real cobrada.
    Si algo falla después de descontar inventario, se revierten los descuentos
    ya aplicados para no dejar existencias inconsistentes.
    """
    db = get_db()
    items_guardar = _items_para_guardar(items)
    subtotal = _redondear(sum(item["subtotal"] for item in items_guardar))
    deducciones = [
        {"motivo": deduccion.motivo, "monto": _redondear(deduccion.monto)}
        for deduccion in (deductions or [])
    ]
    total_deducciones = _redondear(
        sum(deduccion["monto"] for deduccion in deducciones)
    )
    total = _redondear(max(subtotal - total_deducciones, 0.0))
    recibido = _redondear(total if monto_recibido is None else monto_recibido)

    if recibido + 0.005 < total:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"El monto recibido ({recibido:.2f}) no cubre el total "
                f"de la cuenta ({total:.2f})"
            ),
        )

    cambio = _redondear(max(recibido - total, 0))
    ahora = datetime.now(timezone.utc)
    # Etiquetas del corte en la zona horaria configurada de la tienda.
    tz_nombre = None
    modo_tienda = "retail"
    if ObjectId.is_valid(tienda_id):
        tienda = await db.negocios.find_one(
            {"_id": ObjectId(tienda_id)},
            {"timezone": 1, "business_mode": 1},
        )
        tz_nombre = (tienda or {}).get("timezone")
        modo_tienda = (tienda or {}).get("business_mode") or "retail"
    etiquetas = etiquetas_fecha(ahora, tz_nombre)
    aplicados: list[tuple[ObjectId, int]] = []
    movimientos: list[dict[str, Any]] = []

    try:
        for item in items:
            # Producto libre / a granel o sin código: no toca inventario.
            if item.is_free_item or not item.producto_id:
                continue

            oid = object_id_or_400(item.producto_id)
            # Validación de existencias desactivada temporalmente: la venta se
            # registra siempre y el stock puede quedar en 0 o negativo.
            actualizado = await db.productos.find_one_and_update(
                {"_id": oid, "tienda_id": tienda_id},
                {
                    "$inc": {"cantidad": -item.cantidad},
                    "$set": {"actualizado_en": ahora},
                },
                return_document=ReturnDocument.AFTER,
            )
            if actualizado is None:
                # El producto ya no existe en catálogo: se guarda la venta
                # igual, sin descontar inventario.
                movimientos.append(
                    {
                        "tienda_id": tienda_id,
                        "producto_id": str(oid),
                        "nombre_producto": item.nombre,
                        "tipo": "salida",
                        "cantidad": item.cantidad,
                        "fecha": ahora,
                    }
                )
                continue

            aplicados.append((oid, item.cantidad))
            movimientos.append(
                {
                    "tienda_id": tienda_id,
                    "producto_id": str(oid),
                    "nombre_producto": actualizado["nombre"],
                    "tipo": "salida",
                    "cantidad": item.cantidad,
                    "fecha": ahora,
                }
            )

        folio = await _siguiente_folio(etiquetas["dia_str"], tienda_id)
        documento = {
            "tienda_id": tienda_id,
            # Aislamiento por tienda Y modo (Ganancia / cortes).
            "store_id": tienda_id,
            "business_mode": modo_tienda,
            "folio": folio,
            "items": items_guardar,
            "subtotal": subtotal,
            "deductions": deducciones,
            "total": total,
            "monto_recibido": recibido,
            "cambio": cambio,
            "fecha": ahora,
            "dia_str": etiquetas["dia_str"],
            "semana_iso": etiquetas["semana_iso"],
            "mes_str": etiquetas["mes_str"],
            "unidades": sum(item["cantidad"] for item in items_guardar),
            "usuario_id": usuario_id,
            "entry_method": entry_method,
            "created_by": created_by,
            "created_by_role": created_by_role,
            "client_tx_id": client_tx_id,
            "order_type": order_type,
        }
        resultado = await db.ventas_cuentas.insert_one(documento)
        documento["_id"] = resultado.inserted_id

        # Marca de actividad de la tienda (panel de administración).
        if ObjectId.is_valid(tienda_id):
            try:
                await db.negocios.update_one(
                    {"_id": ObjectId(tienda_id)},
                    {"$set": {"last_sale_at": ahora}},
                )
            except Exception:  # noqa: BLE001
                logger.exception("No se pudo actualizar last_sale_at")
    except Exception:
        # Revertir cualquier descuento aplicado antes del fallo.
        for oid, cantidad in aplicados:
            try:
                await db.productos.update_one(
                    {"_id": oid, "tienda_id": tienda_id},
                    {
                        "$inc": {"cantidad": cantidad},
                        "$set": {"actualizado_en": datetime.now(timezone.utc)},
                    },
                )
            except Exception:  # noqa: BLE001
                logger.exception(
                    "No se pudo revertir el stock del producto %s", oid
                )
        raise

    if movimientos:
        try:
            await db.movimientos_inventario.insert_many(movimientos)
        except Exception:  # noqa: BLE001 - la venta ya quedó registrada
            logger.exception(
                "No se pudieron registrar los movimientos de la venta %s",
                documento.get("folio"),
            )

    return documento

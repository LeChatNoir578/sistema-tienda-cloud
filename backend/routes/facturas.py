"""Rutas base de facturación (fase 2) listas para conectar desde el frontend."""

from __future__ import annotations

import logging
import secrets
from datetime import datetime, timezone
from typing import Any

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument

from ..database import get_db
from ..dependencies import get_current_user, object_id_or_400
from ..models import FacturaCreate, FacturaOut
from ..serializers import doc_to_api

logger = logging.getLogger("sistema_tienda.facturas")

router = APIRouter(prefix="/facturas", tags=["Facturas"])


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _generar_folio() -> str:
    """Folio único legible: FAC-AAAAMMDD-XXXXXX."""
    ahora = datetime.now(timezone.utc)
    return f"FAC-{ahora:%Y%m%d}-{secrets.token_hex(3).upper()}"


@router.get("", response_model=list[FacturaOut])
async def listar_facturas(
    limite: int = Query(default=100, ge=1, le=500),
    _usuario: dict = Depends(get_current_user),
) -> list[FacturaOut]:
    """Lista las facturas más recientes (máximo 500 por consulta)."""
    documentos = (
        await get_db()
        .facturas.find({})
        .sort("fecha", -1)
        .limit(limite)
        .to_list(None)
    )
    return [FacturaOut(**doc_to_api(documento)) for documento in documentos]


@router.get("/{factura_id}", response_model=FacturaOut)
async def obtener_factura(
    factura_id: str,
    _usuario: dict = Depends(get_current_user),
) -> FacturaOut:
    """Obtiene una factura por ID."""
    oid = object_id_or_400(factura_id)
    documento = await get_db().facturas.find_one({"_id": oid})
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Factura no encontrada",
        )
    return FacturaOut(**doc_to_api(documento))


@router.post("", response_model=FacturaOut, status_code=status.HTTP_201_CREATED)
async def crear_factura(
    payload: FacturaCreate,
    usuario: dict = Depends(get_current_user),
) -> FacturaOut:
    """Crea una factura, descuenta stock de los productos y registra salidas.

    Si algún producto no tiene existencias suficientes, se revierten los
    descuentos ya aplicados y se responde 409 para mantener la consistencia.
    """
    db = get_db()
    aplicados: list[tuple[ObjectId, int, str]] = []
    movimientos: list[dict[str, Any]] = []
    ahora = _now()

    try:
        for item in payload.items:
            if not item.producto_id:
                continue

            oid = object_id_or_400(item.producto_id)
            actualizado = await db.productos.find_one_and_update(
                {"_id": oid, "cantidad": {"$gte": item.cantidad}},
                {
                    "$inc": {"cantidad": -item.cantidad},
                    "$set": {"actualizado_en": ahora},
                },
                return_document=ReturnDocument.AFTER,
            )
            if actualizado is None:
                existe = await db.productos.find_one({"_id": oid}, {"nombre": 1})
                detalle = (
                    f"Stock insuficiente para '{existe.get('nombre', item.nombre)}'"
                    if existe
                    else f"El producto '{item.nombre}' ya no existe"
                )
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT, detail=detalle
                )

            aplicados.append((oid, item.cantidad, actualizado["nombre"]))
            movimientos.append(
                {
                    "producto_id": str(oid),
                    "nombre_producto": actualizado["nombre"],
                    "tipo": "salida",
                    "cantidad": item.cantidad,
                    "fecha": ahora,
                }
            )

        total = round(
            sum(item.cantidad * item.precio_unitario for item in payload.items), 2
        )
        documento = {
            "folio": _generar_folio(),
            "items": [item.model_dump() for item in payload.items],
            "total": total,
            "fecha": ahora,
            "usuario_id": str(usuario["_id"]),
        }
        resultado = await db.facturas.insert_one(documento)
        documento["_id"] = resultado.inserted_id
    except Exception:
        # Revertir cualquier descuento de stock aplicado antes del fallo.
        for oid, cantidad, _nombre in aplicados:
            try:
                await db.productos.update_one(
                    {"_id": oid},
                    {
                        "$inc": {"cantidad": cantidad},
                        "$set": {"actualizado_en": _now()},
                    },
                )
            except Exception:  # noqa: BLE001
                logger.exception("No se pudo revertir el stock del producto %s", oid)
        raise

    if movimientos:
        try:
            await db.movimientos_inventario.insert_many(movimientos)
        except Exception:  # noqa: BLE001 - la factura ya es válida
            logger.exception("No se pudieron registrar los movimientos de la factura")

    return FacturaOut(**doc_to_api(documento))

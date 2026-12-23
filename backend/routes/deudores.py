"""Fiado / Deudores: cuentas por cobrar con abonos y liquidación."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, status
from pymongo import ReturnDocument
from pymongo.errors import DuplicateKeyError

from ..auditoria import registrar_auditoria
from ..database import get_db
from ..idempotencia import duplicado, recordar, respuesta_previa
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    identidad_usuario,
    object_id_or_400,
    require_modo_retail,
    require_owner,
)
from ..models import (
    DeudorCargo,
    DeudorCreate,
    DeudorItem,
    DeudorListOut,
    DeudorOut,
    DeudorPago,
    DeudorPagoOut,
    MensajeOut,
)
from ..serializers import doc_to_api
from ..tz import etiquetas_fecha

logger = logging.getLogger("sistema_tienda.deudores")


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


def _redondear(valor: Any) -> float:
    return round(float(valor or 0), 2)


def _items_para_guardar(items: list[DeudorItem]) -> list[dict[str, Any]]:
    return [
        {
            "name": item.nombre,
            "quantity": item.cantidad,
            "price": _redondear(item.precio),
        }
        for item in items
    ]


def _monto_de_items(items: list[dict[str, Any]]) -> float:
    return _redondear(sum(item["quantity"] * item["price"] for item in items))


def _deudor_out(documento: dict[str, Any], duplicate: bool = False) -> DeudorOut:
    data = doc_to_api(documento) or {}
    return DeudorOut(
        id=data.get("id", ""),
        name=data.get("name", ""),
        reason=data.get("reason"),
        telefono=data.get("telefono"),
        items=[DeudorItem(**item) for item in data.get("items", [])],
        total_debt=_redondear(data.get("total_debt", 0)),
        payments=data.get("payments", []),
        created_by=data.get("created_by"),
        created_by_role=data.get("created_by_role"),
        ultimo_movimiento_por=data.get("ultimo_movimiento_por"),
        created_at=data.get("created_at"),
        updated_at=data.get("updated_at"),
        duplicate=duplicate,
    )


async def _registrar_abono_en_corte(
    nombre: str,
    monto: float,
    usuario_id: str,
    tienda_id: str,
    ahora: datetime,
) -> None:
    """Registra el abono como ingreso del corte del día (opcional)."""
    if monto <= 0:
        return
    db = get_db()
    tienda = await db.negocios.find_one(
        {"_id": ObjectId(tienda_id)}, {"timezone": 1}
    ) if ObjectId.is_valid(tienda_id) else None
    etiquetas = etiquetas_fecha(ahora, (tienda or {}).get("timezone"))
    clave = f"{tienda_id}:abono-{etiquetas['dia_str']}"
    contador = await db.contadores.find_one_and_update(
        {"_id": clave},
        {"$inc": {"secuencia": 1}},
        upsert=True,
        return_document=ReturnDocument.AFTER,
    )
    secuencia = int(contador.get("secuencia", 1)) if contador else 1
    folio = f"A-{etiquetas['dia_str'].replace('-', '')}-{secuencia:03d}"
    documento = {
        "tienda_id": tienda_id,
        # Los abonos de fiado son de Modo Tienda.
        "store_id": tienda_id,
        "business_mode": "retail",
        "folio": folio,
        "items": [
            {
                "producto_id": None,
                "codigo_barras": None,
                "nombre": f"Abono fiado · {nombre}",
                "cantidad": 1,
                "precio_unitario": monto,
                "subtotal": monto,
                "is_free_item": True,
                "peso_kg": None,
            }
        ],
        "subtotal": monto,
        "deductions": [],
        "total": monto,
        "monto_recibido": monto,
        "cambio": 0.0,
        "fecha": ahora,
        "dia_str": etiquetas["dia_str"],
        "semana_iso": etiquetas["semana_iso"],
        "mes_str": etiquetas["mes_str"],
        "unidades": 1,
        "usuario_id": usuario_id,
        "entry_method": "fiado",
    }
    await db.ventas_cuentas.insert_one(documento)


# Rutas sin prefijo: se montan en /debtors y /deudores.
_rutas = APIRouter(
    dependencies=[
        Depends(get_current_user),
        Depends(require_modo_retail),
    ]
)


@_rutas.get("", response_model=DeudorListOut)
async def listar_deudores(
    tienda_id: str = Depends(get_current_tienda),
) -> DeudorListOut:
    """Deudores activos (deuda > 0), por nombre, y el gran total por cobrar."""
    documentos = await (
        get_db()
        .debtors.find({"tienda_id": tienda_id, "total_debt": {"$gt": 0}})
        .to_list(None)
    )
    deudores = [_deudor_out(doc) for doc in documentos]
    deudores.sort(key=lambda d: d.name.casefold())
    gran_total = _redondear(sum(d.total_debt for d in deudores))
    return DeudorListOut(debtors=deudores, grand_total=gran_total)


@_rutas.post("", response_model=DeudorOut, status_code=status.HTTP_201_CREATED)
async def crear_deudor(
    payload: DeudorCreate,
    tienda_id: str = Depends(get_current_tienda),
    usuario: dict = Depends(get_current_user),
) -> DeudorOut:
    """Crea la cuenta o suma a la persona existente (mismo nombre, sin mayúsculas)."""
    db = get_db()
    ahora = _ahora()

    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await db.debtors.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(_deudor_out(doc, duplicate=True))

    items = _items_para_guardar(payload.items)
    monto = (
        _redondear(payload.total_debt)
        if payload.total_debt is not None
        else _monto_de_items(items)
    )
    if monto <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Indica cuánto debe (monto mayor a 0).",
        )

    nombre_lower = payload.name.casefold()
    creado_por, rol = identidad_usuario(usuario)
    suma: dict[str, Any] = {
        "$inc": {"total_debt": monto},
        "$set": {
            "updated_at": ahora,
            "ultimo_movimiento_por": creado_por,
            "ultimo_movimiento_rol": rol,
        },
    }
    if items:
        suma["$push"] = {"items": {"$each": items}}
    if payload.reason:
        suma["$set"]["reason"] = payload.reason
    if payload.telefono:
        suma["$set"]["telefono"] = payload.telefono

    existente = await db.debtors.find_one_and_update(
        {"tienda_id": tienda_id, "name_lower": nombre_lower},
        suma,
        return_document=ReturnDocument.AFTER,
    )
    if existente is not None:
        await recordar(
            tienda_id,
            payload.client_tx_id,
            "create_debtor",
            coleccion="debtors",
            doc_id=existente["_id"],
        )
        return _deudor_out(existente)

    documento = {
        "tienda_id": tienda_id,
        "name": payload.name,
        "name_lower": nombre_lower,
        "reason": payload.reason,
        "telefono": payload.telefono,
        "items": items,
        "total_debt": monto,
        "payments": [],
        "created_at": ahora,
        "updated_at": ahora,
        "created_by": creado_por,
        "created_by_role": rol,
    }
    try:
        resultado = await db.debtors.insert_one(documento)
    except DuplicateKeyError:
        # Otra petición creó a la persona al mismo tiempo: se suma.
        actualizado = await db.debtors.find_one_and_update(
            {"tienda_id": tienda_id, "name_lower": nombre_lower},
            suma,
            return_document=ReturnDocument.AFTER,
        )
        if actualizado is None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="No se pudo guardar la cuenta. Intenta de nuevo.",
            ) from None
        await recordar(
            tienda_id,
            payload.client_tx_id,
            "create_debtor",
            coleccion="debtors",
            doc_id=actualizado["_id"],
        )
        return _deudor_out(actualizado)

    documento["_id"] = resultado.inserted_id
    await recordar(
        tienda_id,
        payload.client_tx_id,
        "create_debtor",
        coleccion="debtors",
        doc_id=resultado.inserted_id,
    )
    return _deudor_out(documento)


@_rutas.post("/{debtor_id}/charge", response_model=DeudorOut)
async def cargar_deuda(
    debtor_id: str,
    payload: DeudorCargo,
    tienda_id: str = Depends(get_current_tienda),
) -> DeudorOut:
    """Agrega productos o un monto extra a la deuda de una persona."""
    oid: ObjectId = object_id_or_400(debtor_id)
    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await get_db().debtors.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(_deudor_out(doc, duplicate=True))

    items = _items_para_guardar(payload.items)
    monto = (
        _redondear(payload.amount)
        if payload.amount is not None
        else _monto_de_items(items)
    )
    if monto <= 0 and not items:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Agrega productos o un monto.",
        )

    cambios: dict[str, Any] = {
        "$inc": {"total_debt": monto},
        "$set": {"updated_at": _ahora()},
    }
    if items:
        cambios["$push"] = {"items": {"$each": items}}
    if payload.reason:
        cambios["$set"]["reason"] = payload.reason

    actualizado = await get_db().debtors.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id},
        cambios,
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Deudor no encontrado",
        )
    await recordar(
        tienda_id,
        payload.client_tx_id,
        "charge_debtor",
        coleccion="debtors",
        doc_id=actualizado["_id"],
    )
    return _deudor_out(actualizado)


@_rutas.post("/{debtor_id}/pay", response_model=DeudorPagoOut)
async def pagar_deuda(
    debtor_id: str,
    payload: DeudorPago,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> DeudorPagoOut:
    """Aplica un abono; si cubre la deuda, la cuenta se liquida y se elimina."""
    db = get_db()
    oid: ObjectId = object_id_or_400(debtor_id)

    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("resultado"):
        return duplicado(DeudorPagoOut(**previa["resultado"], duplicate=True))

    deudor = await db.debtors.find_one({"_id": oid, "tienda_id": tienda_id})
    if deudor is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Deudor no encontrado",
        )

    creado_por, rol = identidad_usuario(usuario)
    pendiente = _redondear(deudor.get("total_debt", 0))
    # Un abono mayor a la deuda se registra sólo por lo que se debía.
    aplicado = _redondear(min(payload.amount, pendiente))
    nuevo_saldo = _redondear(pendiente - aplicado)
    ahora = _ahora()

    if nuevo_saldo <= 0.005:
        await db.debtors.delete_one({"_id": oid, "tienda_id": tienda_id})
        estado = "paid_off"
    else:
        actualizado = await db.debtors.find_one_and_update(
            {"_id": oid, "tienda_id": tienda_id},
            {
                "$set": {
                    "total_debt": nuevo_saldo,
                    "updated_at": ahora,
                    "ultimo_movimiento_por": creado_por,
                    "ultimo_movimiento_rol": rol,
                },
                "$push": {
                    "payments": {
                        "amount": aplicado,
                        "date": ahora,
                        "created_by": creado_por,
                        "created_by_role": rol,
                    }
                },
            },
            return_document=ReturnDocument.AFTER,
        )
        estado = "partial"

    if payload.registrar_en_corte:
        try:
            await _registrar_abono_en_corte(
                deudor.get("name", ""),
                aplicado,
                str(usuario["_id"]),
                tienda_id,
                ahora,
            )
        except Exception:  # noqa: BLE001 - el abono ya quedó aplicado
            logger.exception("No se pudo registrar el abono en el corte")

    deudor_restante = None
    if estado == "partial":
        deudor_restante = _deudor_out(
            await db.debtors.find_one({"_id": oid, "tienda_id": tienda_id}) or {}
        )

    await recordar(
        tienda_id,
        payload.client_tx_id,
        "pay_debtor",
        resultado={
            "status": estado,
            "abonado": aplicado,
            "remaining": nuevo_saldo,
        },
    )
    return DeudorPagoOut(
        status=estado,
        abonado=aplicado,
        remaining=nuevo_saldo,
        debtor=deudor_restante,
    )


@_rutas.delete("/{debtor_id}", response_model=MensajeOut)
async def eliminar_deudor(
    debtor_id: str,
    tienda_id: str = Depends(get_current_tienda),
    _dueno: dict = Depends(require_owner),
) -> MensajeOut:
    """Borra una cuenta de fiado por error."""
    oid: ObjectId = object_id_or_400(debtor_id)
    eliminado = await get_db().debtors.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Deudor no encontrado",
        )
    await registrar_auditoria(
        "delete_debtor",
        actor=_dueno,
        store_id=tienda_id,
        details={
            "deudor": eliminado.get("name"),
            "deuda": eliminado.get("total_debt"),
        },
    )
    return MensajeOut(
        ok=True,
        mensaje=f"Cuenta de '{eliminado.get('name', '')}' eliminada",
        id=str(oid),
    )


router = APIRouter()
router.include_router(_rutas, prefix="/debtors", tags=["Fiado / Deudores"])

router_es = APIRouter()
router_es.include_router(_rutas, prefix="/deudores", tags=["Fiado / Deudores"])

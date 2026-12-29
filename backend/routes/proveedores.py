"""Agenda de proveedores y seguimiento de llegadas."""

from __future__ import annotations

import calendar
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, status
from pymongo import ReturnDocument

from ..database import get_db
from ..dependencies import (
    get_current_modo,
    get_current_tienda,
    get_current_user,
    object_id_or_400,
)
from ..models import (
    MensajeOut,
    SupplierCreate,
    SupplierOut,
    SupplierStatusUpdate,
    SupplierUpdate,
)
from ..serializers import doc_to_api

router = APIRouter(
    prefix="/suppliers",
    tags=["Proveedores"],
    dependencies=[Depends(get_current_user)],
)

RECURRENTES = {"weekly", "biweekly", "monthly"}


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


def _utc(valor: Optional[datetime]) -> Optional[datetime]:
    if valor is None:
        return None
    if valor.tzinfo is None:
        return valor.replace(tzinfo=timezone.utc)
    return valor.astimezone(timezone.utc)


def _filtro(
    tienda_id: str,
    modo: str,
    extra: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    """Aislamiento estricto: tienda y giro salen de la sesión autenticada."""
    filtro: dict[str, Any] = {
        "store_id": tienda_id,
        "business_mode": modo,
    }
    if extra:
        filtro.update(extra)
    return filtro


def _supplier_out(doc: dict[str, Any]) -> SupplierOut:
    data = doc_to_api(doc) or {}
    return SupplierOut(
        id=data.get("id", ""),
        name=data.get("name", ""),
        phone=data.get("phone"),
        products_note=data.get("products_note"),
        next_visit_date=data.get("next_visit_date") or _ahora(),
        recurrence=data.get("recurrence", "once"),
        last_status=data.get("last_status", "pending"),
        missed_count=int(data.get("missed_count", 0) or 0),
        last_visit_note=data.get("last_visit_note"),
        last_visit_at=data.get("last_visit_at"),
        monto_por_pagar=float(data.get("monto_por_pagar", 0.0) or 0.0),
        fecha_proximo_pago=data.get("fecha_proximo_pago"),
        nota_deuda=data.get("nota_deuda"),
        created_at=data.get("created_at"),
        updated_at=data.get("updated_at"),
    )


def _sumar_mes(fecha: datetime) -> datetime:
    anio = fecha.year + (1 if fecha.month == 12 else 0)
    mes = 1 if fecha.month == 12 else fecha.month + 1
    dia = min(fecha.day, calendar.monthrange(anio, mes)[1])
    return fecha.replace(year=anio, month=mes, day=dia)


def _avanzar(fecha: datetime, recurrencia: str) -> datetime:
    if recurrencia == "weekly":
        return fecha + timedelta(days=7)
    if recurrencia == "biweekly":
        return fecha + timedelta(days=14)
    if recurrencia == "monthly":
        return _sumar_mes(fecha)
    return fecha


@router.get("", response_model=list[SupplierOut])
async def listar_proveedores(
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> list[SupplierOut]:
    """Proveedores del negocio, con la próxima visita más cercana arriba."""
    documentos = await (
        get_db()
        .suppliers.find(_filtro(tienda_id, modo))
        .sort([("next_visit_date", 1), ("_id", 1)])
        .to_list(None)
    )
    return [_supplier_out(doc) for doc in documentos]


@router.post(
    "", response_model=SupplierOut, status_code=status.HTTP_201_CREATED
)
async def crear_proveedor(
    payload: SupplierCreate,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> SupplierOut:
    """Registra un proveedor y su próxima visita esperada."""
    ahora = _ahora()
    documento = {
        "store_id": tienda_id,
        "tienda_id": tienda_id,
        "business_mode": modo,
        "name": payload.name,
        "phone": payload.phone,
        "products_note": payload.products_note,
        "next_visit_date": _utc(payload.next_visit_date) or ahora,
        "recurrence": payload.recurrence,
        "last_status": "pending",
        "missed_count": 0,
        "last_visit_note": payload.last_visit_note,
        "last_visit_at": None,
        "monto_por_pagar": payload.monto_por_pagar,
        "fecha_proximo_pago": _utc(payload.fecha_proximo_pago),
        "nota_deuda": payload.nota_deuda,
        "created_at": ahora,
        "updated_at": ahora,
    }
    resultado = await get_db().suppliers.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _supplier_out(documento)


@router.patch("/{supplier_id}/status", response_model=SupplierOut)
async def cambiar_estado_proveedor(
    supplier_id: str,
    payload: SupplierStatusUpdate,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> SupplierOut:
    """Marca llegada (y avanza recurrencia) o falta (y permite reprogramar)."""
    oid: ObjectId = object_id_or_400(supplier_id)
    db = get_db()
    actual = await db.suppliers.find_one(
        _filtro(tienda_id, modo, {"_id": oid})
    )
    if actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Proveedor no encontrado",
        )

    ahora = _ahora()
    cambios: dict[str, Any] = {"updated_at": ahora}
    incremento: dict[str, int] = {}

    if payload.status == "arrived":
        cambios.update({"last_status": "arrived", "last_visit_at": ahora})
        if payload.note is not None:
            cambios["last_visit_note"] = payload.note.strip() or None
        recurrencia = str(actual.get("recurrence") or "once")
        if recurrencia in RECURRENTES:
            base = _utc(actual.get("next_visit_date")) or ahora
            if base < ahora:
                base = ahora
            cambios["next_visit_date"] = _avanzar(base, recurrencia)
    else:
        cambios.update({"last_status": "missed", "last_missed_at": ahora})
        if payload.next_visit_date is not None:
            cambios["next_visit_date"] = _utc(payload.next_visit_date)
        if payload.note is not None:
            cambios["last_visit_note"] = payload.note.strip() or None
        incremento["missed_count"] = 1

    update: dict[str, Any] = {"$set": cambios}
    if incremento:
        update["$inc"] = incremento

    actualizado = await db.suppliers.find_one_and_update(
        _filtro(tienda_id, modo, {"_id": oid}),
        update,
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Proveedor no encontrado",
        )
    return _supplier_out(actualizado)


@router.patch("/{supplier_id}", response_model=SupplierOut)
async def actualizar_proveedor(
    supplier_id: str,
    payload: SupplierUpdate,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> SupplierOut:
    """Actualización parcial: saldo (monto por pagar), fecha de pago y nota.

    Permite registrar un abono (monto a 0) o editar el saldo/deuda.
    """
    oid: ObjectId = object_id_or_400(supplier_id)
    campos = payload.model_fields_set
    if (
        "monto_por_pagar" in campos
        and payload.monto_por_pagar is not None
        and payload.monto_por_pagar < 0
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El monto por pagar no puede ser negativo.",
        )
    cambios: dict[str, Any] = {"updated_at": _ahora()}
    if "monto_por_pagar" in campos and payload.monto_por_pagar is not None:
        cambios["monto_por_pagar"] = float(payload.monto_por_pagar)
    if (
        "fecha_proximo_pago" in campos
        and payload.fecha_proximo_pago is not None
    ):
        cambios["fecha_proximo_pago"] = _utc(payload.fecha_proximo_pago)
    if "nota_deuda" in campos and payload.nota_deuda is not None:
        cambios["nota_deuda"] = (
            " ".join(str(payload.nota_deuda).split()) or None
        )
    actualizado = await get_db().suppliers.find_one_and_update(
        _filtro(tienda_id, modo, {"_id": oid}),
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Proveedor no encontrado",
        )
    return _supplier_out(actualizado)


@router.delete("/{supplier_id}", response_model=MensajeOut)
async def eliminar_proveedor(
    supplier_id: str,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> MensajeOut:
    """Elimina el proveedor sólo dentro de su tienda y giro."""
    oid: ObjectId = object_id_or_400(supplier_id)
    eliminado = await get_db().suppliers.find_one_and_delete(
        _filtro(tienda_id, modo, {"_id": oid})
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Proveedor no encontrado",
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Proveedor '{eliminado.get('name', '')}' eliminado",
        id=supplier_id,
    )

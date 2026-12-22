"""Turnos de caja: apertura, corte en vivo y cierre con diferencia."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument

from ..database import get_db
from ..dependencies import (
    filtro_modo,
    get_current_tienda,
    get_current_user,
    nombre_empleado,
    object_id_or_400,
    require_modo,
)
from ..models import TurnoAbrir, TurnoCerrar, TurnoOut
from ..serializers import doc_to_api

logger = logging.getLogger("sistema_tienda.turnos")

router = APIRouter(
    prefix="/shifts",
    tags=["Turnos (Comida)"],
    dependencies=[Depends(get_current_user), Depends(require_modo('food'))],
)


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


def _r(valor: Any) -> float:
    return round(float(valor or 0), 2)


async def _ventas_del_turno(
    tienda_id: str,
    desde: datetime,
    hasta: Optional[datetime],
    quien: Optional[str] = None,
) -> dict[str, float]:
    """Suma y cuenta las ventas del rango (opcionalmente de una persona)."""
    modo = "retail"
    if ObjectId.is_valid(tienda_id):
        tienda = await get_db().negocios.find_one(
            {"_id": ObjectId(tienda_id)}, {"business_mode": 1}
        )
        modo = (tienda or {}).get("business_mode") or "retail"
    filtro: dict[str, Any] = {
        **filtro_modo(tienda_id, modo),
        "fecha": {"$gte": desde},
    }
    if hasta is not None:
        filtro["fecha"]["$lte"] = hasta
    if quien:
        filtro["created_by"] = quien

    pipeline = [
        {"$match": filtro},
        {
            "$group": {
                "_id": None,
                "total": {"$sum": "$total"},
                "cuentas": {"$sum": 1},
            }
        },
    ]
    resultado = await get_db().ventas_cuentas.aggregate(pipeline).to_list(1)
    if not resultado:
        return {"total": 0.0, "cuentas": 0.0}
    return {
        "total": _r(resultado[0].get("total", 0)),
        "cuentas": float(resultado[0].get("cuentas", 0)),
    }


async def _turno_out(
    documento: dict[str, Any], usuario: dict[str, Any]
) -> TurnoOut:
    """Turno con totales en vivo (si sigue abierto) o los guardados al cerrar."""
    data = doc_to_api(documento) or {}
    abierto = data.get("status", "open") == "open"

    ventas = _r(data.get("ventas", 0))
    cuentas = int(data.get("cuentas", 0))
    my_sales = 0.0
    my_orders = 0

    if abierto:
        desde = data.get("opened_at") or _ahora()
        vivo = await _ventas_del_turno(
            str(data.get("tienda_id", "")), desde, None
        )
        ventas = vivo["total"]
        cuentas = int(vivo["cuentas"])
        mio = await _ventas_del_turno(
            str(data.get("tienda_id", "")),
            desde,
            None,
            quien=nombre_empleado(usuario),
        )
        my_sales = mio["total"]
        my_orders = int(mio["cuentas"])
        expected = _r(_r(data.get("opening_cash", 0)) + ventas)
    else:
        expected = _r(data.get("expected_cash", 0))
        my_sales = _r(data.get("my_sales", 0))
        my_orders = int(data.get("my_orders", 0))

    return TurnoOut(
        id=data.get("id", ""),
        opened_by=data.get("opened_by", ""),
        closed_by=data.get("closed_by"),
        opening_cash=_r(data.get("opening_cash", 0)),
        expected_cash=expected,
        actual_cash=(
            _r(data["actual_cash"]) if data.get("actual_cash") is not None else None
        ),
        difference=(
            _r(data["difference"]) if data.get("difference") is not None else None
        ),
        status=data.get("status", "open"),
        ventas=ventas,
        cuentas=cuentas,
        my_sales=my_sales,
        my_orders=my_orders,
        opened_at=data.get("opened_at"),
        closed_at=data.get("closed_at"),
    )


@router.get("/current", response_model=Optional[TurnoOut])
async def turno_actual(
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> Optional[TurnoOut]:
    """Turno abierto con totales acumulados en vivo (o null)."""
    documento = await get_db().shifts.find_one(
        {"tienda_id": tienda_id, "status": "open"}
    )
    if documento is None:
        return None
    return await _turno_out(documento, usuario)


@router.post("/open", response_model=TurnoOut)
async def abrir_turno(
    payload: TurnoAbrir,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> TurnoOut:
    """Abre un turno con fondo inicial en caja."""
    db = get_db()
    existente = await db.shifts.find_one(
        {"tienda_id": tienda_id, "status": "open"}
    )
    if existente is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya hay un turno abierto. Ciérralo antes de abrir otro.",
        )

    documento = {
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "opened_by": nombre_empleado(usuario),
        "opening_cash": _r(payload.opening_cash),
        "status": "open",
        "opened_at": _ahora(),
        "closed_at": None,
    }
    resultado = await db.shifts.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return await _turno_out(documento, usuario)


@router.post("/{shift_id}/close", response_model=TurnoOut)
async def cerrar_turno(
    shift_id: str,
    payload: TurnoCerrar,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> TurnoOut:
    """Cierra el turno contando la caja y calculando sobra/falta."""
    db = get_db()
    oid: ObjectId = object_id_or_400(shift_id)
    turno = await db.shifts.find_one({"_id": oid, "tienda_id": tienda_id})
    if turno is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Turno no encontrado",
        )
    if turno.get("status") != "open":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="El turno ya está cerrado",
        )

    desde = turno.get("opened_at") or _ahora()
    vivo = await _ventas_del_turno(tienda_id, desde, None)
    esperado = _r(_r(turno.get("opening_cash", 0)) + vivo["total"])
    actual = _r(payload.actual_cash)
    diferencia = _r(actual - esperado)

    cerrado = await db.shifts.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id, "status": "open"},
        {
            "$set": {
                "status": "closed",
                "closed_by": nombre_empleado(usuario),
                "closed_at": _ahora(),
                "expected_cash": esperado,
                "actual_cash": actual,
                "difference": diferencia,
                "ventas": vivo["total"],
                "cuentas": int(vivo["cuentas"]),
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if cerrado is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="El turno ya está cerrado",
        )
    return await _turno_out(cerrado, usuario)


@router.get("", response_model=list[TurnoOut])
async def listar_turnos(
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
    limite: int = Query(default=7, ge=1, le=50),
) -> list[TurnoOut]:
    """Últimos turnos (abiertos o cerrados) de la tienda, más reciente primero."""
    documentos = await (
        get_db()
        .shifts.find({"tienda_id": tienda_id})
        .sort("opened_at", -1)
        .limit(limite)
        .to_list(None)
    )
    return [await _turno_out(doc, usuario) for doc in documentos]

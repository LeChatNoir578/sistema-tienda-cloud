"""Cuentas por empleado: cajeros dentro de una misma tienda (solo dueño)."""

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
from ..dependencies import (
    get_current_tienda,
    object_id_or_400,
    require_owner,
    rol_efectivo,
)
from ..models import (
    EmpleadoCreate,
    EmpleadoOut,
    EmpleadoUpdate,
    MensajeOut,
)
from ..security import hash_password

logger = logging.getLogger("sistema_tienda.empleados")

MODOS_NEGOCIO = {"retail", "food", "livestock", "hardware"}

_rutas = APIRouter(dependencies=[Depends(require_owner)])


async def _modo_tienda(tienda_id: str) -> str:
    """Giro activo de la tienda (retail si no existe)."""
    if not ObjectId.is_valid(tienda_id):
        return "retail"
    tienda = await get_db().negocios.find_one(
        {"_id": ObjectId(tienda_id)}, {"business_mode": 1}
    )
    modo = str((tienda or {}).get("business_mode") or "retail").strip()
    return modo if modo in MODOS_NEGOCIO else "retail"


def _filtro_empleados(tienda_id: str, modo: str) -> dict[str, Any]:
    """Aísla empleados por tienda (store_id) y giro (business_mode).

    Los documentos antiguos sin ``store_id`` se aceptan sólo si su
    ``tienda_id`` coincide; los que no tienen ``business_mode`` cuentan
    únicamente dentro de retail.
    """
    filtro_tienda: dict[str, Any] = {
        "$or": [
            {"store_id": tienda_id},
            {"store_id": None, "tienda_id": tienda_id},
        ]
    }
    if modo == "retail":
        filtro_modo: dict[str, Any] = {
            "$or": [
                {"business_mode": "retail"},
                {"business_mode": {"$exists": False}},
                {"business_mode": None},
                {"business_mode": ""},
            ]
        }
    else:
        filtro_modo = {"business_mode": modo}
    return {"$and": [filtro_tienda, filtro_modo]}


def _empleado_out(doc: dict[str, Any]) -> EmpleadoOut:
    rol = rol_efectivo(doc)
    modo = str(doc.get("business_mode") or "").strip() or None
    store_id = str(doc.get("store_id") or doc.get("tienda_id") or "").strip()
    return EmpleadoOut(
        id=str(doc.get("_id", "")),
        name=str(
            doc.get("display_name")
            or ("Dueño" if rol == "owner" else doc.get("username", ""))
        ),
        username=str(doc.get("username", "")),
        role=rol,
        active=doc.get("active", True) is not False,
        store_id=store_id or None,
        business_mode=modo,
        created_at=doc.get("creado_en"),
    )


async def _empleado_de_la_tienda(
    employee_id: str, tienda_id: str, modo: Optional[str] = None
) -> dict:
    oid: ObjectId = object_id_or_400(employee_id)
    modo = modo or await _modo_tienda(tienda_id)
    empleado = await get_db().usuarios.find_one(
        {"_id": oid, **_filtro_empleados(tienda_id, modo)}
    )
    if empleado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Empleado no encontrado",
        )
    return empleado


@_rutas.get("", response_model=list[EmpleadoOut])
async def listar_empleados(
    tienda_id: str = Depends(get_current_tienda),
) -> list[EmpleadoOut]:
    """Empleados de la tienda actual (sin contraseñas ni hashes)."""
    modo = await _modo_tienda(tienda_id)
    documentos = await (
        get_db()
        .usuarios.find(
            _filtro_empleados(tienda_id, modo),
            {"password_hash": 0},
        )
        .to_list(None)
    )
    empleados = [_empleado_out(doc) for doc in documentos]
    # Dueño primero y luego por nombre.
    empleados.sort(key=lambda e: (e.role != "owner", e.name.casefold()))
    return empleados


@_rutas.post(
    "", response_model=EmpleadoOut, status_code=status.HTTP_201_CREATED
)
async def crear_empleado(
    payload: EmpleadoCreate,
    tienda_id: str = Depends(get_current_tienda),
    dueno: dict = Depends(require_owner),
) -> EmpleadoOut:
    """Crea un cajero nuevo en la tienda y giro activos."""
    db = get_db()
    modo = await _modo_tienda(tienda_id)
    # El login es por usuario, por lo que debe ser único globalmente.
    existente = await db.usuarios.find_one(
        {"username": payload.username}, {"_id": 1}
    )
    if existente is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ese usuario ya está en uso. Elige otro.",
        )

    ahora = datetime.now(timezone.utc)
    documento = {
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "business_mode": modo,
        "username": payload.username,
        "password_hash": hash_password(payload.password),
        "nombre_tienda": dueno.get("nombre_tienda", "Mi Tienda"),
        "rol": "vendedor",
        "role": "cashier",
        "display_name": payload.name,
        "active": True,
        "creado_en": ahora,
    }
    try:
        resultado = await db.usuarios.insert_one(documento)
    except DuplicateKeyError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ese usuario ya está en uso. Elige otro.",
        ) from exc

    documento["_id"] = resultado.inserted_id
    return _empleado_out(documento)


@_rutas.patch("/{employee_id}", response_model=EmpleadoOut)
async def actualizar_empleado(
    employee_id: str,
    payload: EmpleadoUpdate,
    tienda_id: str = Depends(get_current_tienda),
    admin: dict = Depends(require_owner),
) -> EmpleadoOut:
    """Cambia nombre, usuario, contraseña/PIN o activa/desactiva."""
    db = get_db()
    modo = await _modo_tienda(tienda_id)
    empleado = await _empleado_de_la_tienda(employee_id, tienda_id, modo)
    if rol_efectivo(empleado) == "owner":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="La cuenta del dueño no se modifica desde Empleados.",
        )

    cambios: dict[str, Any] = {}
    campos = payload.model_fields_set
    if "name" in campos and payload.name is not None:
        cambios["display_name"] = payload.name
    if "username" in campos and payload.username is not None:
        if payload.username != empleado.get("username"):
            duplicado = await db.usuarios.find_one(
                {
                    "username": payload.username,
                    "_id": {"$ne": empleado["_id"]},
                },
                {"_id": 1},
            )
            if duplicado is not None:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Ese usuario ya está en uso. Elige otro.",
                )
            cambios["username"] = payload.username
    if "password" in campos and payload.password:
        cambios["password_hash"] = hash_password(payload.password)
    if "active" in campos and payload.active is not None:
        cambios["active"] = payload.active

    if not cambios:
        return _empleado_out(empleado)

    cambios["actualizado_en"] = datetime.now(timezone.utc)
    filtro_empleado = {
        "_id": empleado["_id"],
        **_filtro_empleados(tienda_id, modo),
    }
    try:
        actualizado = await db.usuarios.find_one_and_update(
            filtro_empleado,
            {"$set": cambios},
            return_document=ReturnDocument.AFTER,
        )
    except DuplicateKeyError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ese usuario ya está en uso. Elige otro.",
        ) from exc

    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Empleado no encontrado",
        )
    if cambios.get("active") is False:
        await registrar_auditoria(
            "deactivate_employee",
            actor=admin,
            store_id=tienda_id,
            details={"empleado": actualizado.get("username")},
        )
    return _empleado_out(actualizado)


@_rutas.delete("/{employee_id}", response_model=MensajeOut)
async def eliminar_empleado(
    employee_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Elimina a un cajero que ya no trabaja en la tienda."""
    modo = await _modo_tienda(tienda_id)
    empleado = await _empleado_de_la_tienda(employee_id, tienda_id, modo)
    if rol_efectivo(empleado) == "owner":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="La cuenta del dueño no se puede eliminar.",
        )
    eliminado = await get_db().usuarios.find_one_and_delete(
        {
            "_id": empleado["_id"],
            **_filtro_empleados(tienda_id, modo),
        }
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Empleado no encontrado",
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Empleado '{eliminado.get('display_name') or eliminado.get('username')}' eliminado",
        id=str(eliminado["_id"]),
    )


router = APIRouter()
router.include_router(_rutas, prefix="/employees", tags=["Empleados"])

router_es = APIRouter()
router_es.include_router(_rutas, prefix="/empleados", tags=["Empleados"])

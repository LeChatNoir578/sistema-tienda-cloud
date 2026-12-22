"""Cuentas por empleado: cajeros dentro de una misma tienda (solo dueño)."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any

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

_rutas = APIRouter(dependencies=[Depends(require_owner)])


async def _modo_tienda(tienda_id: str) -> str:
    """Giro activo de la tienda (retail si no existe)."""
    if not ObjectId.is_valid(tienda_id):
        return "retail"
    tienda = await get_db().negocios.find_one(
        {"_id": ObjectId(tienda_id)}, {"business_mode": 1}
    )
    return str((tienda or {}).get("business_mode") or "retail")


def _filtro_empleados(tienda_id: str, modo: str) -> dict[str, Any]:
    """Cada giro tiene sus empleados; los antiguos cuentan sólo en retail."""
    base: dict[str, Any] = {"tienda_id": tienda_id}
    if modo == "retail":
        base["$or"] = [
            {"business_mode": "retail"},
            {"business_mode": {"$exists": False}},
        ]
    else:
        base["business_mode"] = modo
    return base


def _empleado_out(doc: dict[str, Any]) -> EmpleadoOut:
    rol = rol_efectivo(doc)
    return EmpleadoOut(
        id=str(doc.get("_id", "")),
        name=str(
            doc.get("display_name")
            or ("Dueño" if rol == "owner" else doc.get("username", ""))
        ),
        username=str(doc.get("username", "")),
        role=rol,
        active=doc.get("active", True) is not False,
        created_at=doc.get("creado_en"),
    )


async def _empleado_de_la_tienda(employee_id: str, tienda_id: str) -> dict:
    oid: ObjectId = object_id_or_400(employee_id)
    modo = await _modo_tienda(tienda_id)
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
    """Crea un cajero nuevo; el usuario no puede repetirse en la tienda."""
    db = get_db()
    existente = await db.usuarios.find_one(
        {
            **_filtro_empleados(tienda_id, await _modo_tienda(tienda_id)),
            "username": payload.username,
        },
        {"_id": 1},
    )
    if existente is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ese usuario ya existe en esta tienda.",
        )

    ahora = datetime.now(timezone.utc)
    modo = await _modo_tienda(tienda_id)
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
    empleado = await _empleado_de_la_tienda(employee_id, tienda_id)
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
                    "tienda_id": tienda_id,
                    "username": payload.username,
                    "_id": {"$ne": empleado["_id"]},
                },
                {"_id": 1},
            )
            if duplicado is not None:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Ese usuario ya existe en esta tienda.",
                )
            cambios["username"] = payload.username
    if "password" in campos and payload.password:
        cambios["password_hash"] = hash_password(payload.password)
    if "active" in campos and payload.active is not None:
        cambios["active"] = payload.active

    if not cambios:
        return _empleado_out(empleado)

    cambios["actualizado_en"] = datetime.now(timezone.utc)
    try:
        actualizado = await db.usuarios.find_one_and_update(
            {"_id": empleado["_id"], "tienda_id": tienda_id},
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
    empleado = await _empleado_de_la_tienda(employee_id, tienda_id)
    if rol_efectivo(empleado) == "owner":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="La cuenta del dueño no se puede eliminar.",
        )
    await get_db().usuarios.delete_one({"_id": empleado["_id"]})
    return MensajeOut(
        ok=True,
        mensaje=f"Empleado '{empleado.get('display_name') or empleado.get('username')}' eliminado",
        id=str(empleado["_id"]),
    )


router = APIRouter()
router.include_router(_rutas, prefix="/employees", tags=["Empleados"])

router_es = APIRouter()
router_es.include_router(_rutas, prefix="/empleados", tags=["Empleados"])

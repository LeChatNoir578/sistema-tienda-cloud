"""Configuración de la tienda actual (modo de negocio, etc.)."""

from __future__ import annotations

from bson import ObjectId
from pymongo import ReturnDocument
from fastapi import APIRouter, Depends, HTTPException, status

from ..database import get_db
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    require_owner,
)
from ..models import StoreConfigUpdate, StoreSettingsUpdate

router = APIRouter(prefix="/store", tags=["Mi Tienda"])


@router.get("")
async def ver_tienda(usuario: dict = Depends(get_current_user)) -> dict:
    """Datos básicos de la tienda de la sesión."""
    tienda_id = str(usuario.get("tienda_id") or "")
    tienda = None
    if ObjectId.is_valid(tienda_id):
        tienda = await get_db().negocios.find_one({"_id": ObjectId(tienda_id)})
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    return {
        "id": str(tienda["_id"]),
        "nombre": tienda.get("nombre", "Mi Tienda"),
        "business_mode": tienda.get("business_mode", "retail"),
        "status": tienda.get("status", "active"),
        **_regionales(tienda),
    }


@router.patch("")
async def cambiar_tienda(
    payload: StoreConfigUpdate,
    tienda_id: str = Depends(get_current_tienda),
    _dueno: dict = Depends(require_owner),
) -> dict:
    """Configuración de la tienda. El tipo de negocio ya no se cambia aquí."""
    if payload.business_mode is not None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=(
                "El tipo de negocio solo lo puede cambiar soporte "
                "(Super Administrador)."
            ),
        )
    if not ObjectId.is_valid(tienda_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    tienda = await get_db().negocios.find_one_and_update(
        {"_id": ObjectId(tienda_id)},
        {"$set": {"business_mode": payload.business_mode}},
        return_document=ReturnDocument.AFTER,
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    return {
        "id": str(tienda["_id"]),
        "nombre": tienda.get("nombre", "Mi Tienda"),
        "business_mode": tienda.get("business_mode", "retail"),
    }


# Alias solicitado por el panel: PATCH /stores/mode
router_stores = APIRouter(prefix="/stores", tags=["Mi Tienda"])


async def _actualizar_modo(payload: StoreConfigUpdate, tienda_id: str) -> dict:
    if not ObjectId.is_valid(tienda_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    tienda = await get_db().negocios.find_one_and_update(
        {"_id": ObjectId(tienda_id)},
        {"$set": {"business_mode": payload.business_mode}},
        return_document=ReturnDocument.AFTER,
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    return {
        "id": str(tienda["_id"]),
        "nombre": tienda.get("nombre", "Mi Tienda"),
        "business_mode": tienda.get("business_mode", "retail"),
    }


@router_stores.patch("/mode")
async def cambiar_modo_tienda(
    payload: StoreConfigUpdate,
    tienda_id: str = Depends(get_current_tienda),
    _dueno: dict = Depends(require_owner),
) -> dict:
    """Bloqueado: el tipo de negocio solo lo cambia el Super Administrador."""
    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail=(
            "El tipo de negocio solo lo puede cambiar soporte "
            "(Super Administrador)."
        ),
    )


@router_stores.get("/mode")
async def ver_modo_tienda(tienda_id: str = Depends(get_current_tienda)) -> dict:
    """Modo actual guardado en la tienda."""
    if not ObjectId.is_valid(tienda_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    tienda = await get_db().negocios.find_one(
        {"_id": ObjectId(tienda_id)}, {"nombre": 1, "business_mode": 1}
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    return {
        "id": str(tienda["_id"]),
        "nombre": tienda.get("nombre", "Mi Tienda"),
        "business_mode": tienda.get("business_mode", "retail"),
    }


REGIONALES = (
    "language",
    "currency_code",
    "currency_symbol",
    "country_phone_code",
    "timezone",
)

DEFAULTS = {
    "language": "es",
    "currency_code": "MXN",
    "currency_symbol": "$",
    "country_phone_code": "52",
    "timezone": "America/Mexico_City",
}


def _regionales(tienda: dict) -> dict:
    return {
        campo: tienda.get(campo) or DEFAULTS[campo] for campo in REGIONALES
    }


@router_stores.get("/settings")
async def ver_settings(tienda_id: str = Depends(get_current_tienda)) -> dict:
    """Configuración regional actual de la tienda."""
    if not ObjectId.is_valid(tienda_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    tienda = await get_db().negocios.find_one({"_id": ObjectId(tienda_id)})
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    return {
        "id": str(tienda["_id"]),
        "nombre": tienda.get("nombre", "Mi Tienda"),
        "business_mode": tienda.get("business_mode", "retail"),
        **_regionales(tienda),
    }


@router_stores.patch("/settings")
async def cambiar_settings(
    payload: StoreSettingsUpdate,
    tienda_id: str = Depends(get_current_tienda),
    _dueno: dict = Depends(require_owner),
) -> dict:
    """Actualiza idioma, moneda, lada de WhatsApp y zona horaria (dueño)."""
    if not ObjectId.is_valid(tienda_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    cambios = {
        campo: getattr(payload, campo)
        for campo in REGIONALES
        if getattr(payload, campo) is not None
    }
    if not cambios:
        return await ver_settings(tienda_id=tienda_id)

    if "currency_symbol" in cambios:
        cambios["currency_symbol"] = cambios["currency_symbol"].strip() or "$"
    if "country_phone_code" in cambios:
        solo_digitos = "".join(
            ch for ch in cambios["country_phone_code"] if ch.isdigit()
        )
        cambios["country_phone_code"] = solo_digitos or "52"

    tienda = await get_db().negocios.find_one_and_update(
        {"_id": ObjectId(tienda_id)},
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    return {
        "id": str(tienda["_id"]),
        "nombre": tienda.get("nombre", "Mi Tienda"),
        "business_mode": tienda.get("business_mode", "retail"),
        **_regionales(tienda),
    }

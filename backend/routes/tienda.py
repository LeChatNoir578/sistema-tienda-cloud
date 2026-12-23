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
    require_owner_o_superadmin,
    rol_efectivo,
)
from ..models import StoreConfigUpdate, StoreSettingsUpdate
from ..suscripciones import datos_suscripcion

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
        **_precios(tienda),
        **await datos_suscripcion(tienda, str(tienda["_id"])),
    }


@router.patch("")
async def cambiar_tienda(
    payload: StoreConfigUpdate,
    tienda_id: str = Depends(get_current_tienda),
    usuario: dict = Depends(require_owner_o_superadmin),
) -> dict:
    """Configuración de la tienda.

    El tipo de negocio solo lo puede cambiar el Super Administrador; dueños
    y cajeros reciben 403.
    """
    if (
        payload.business_mode is not None
        and rol_efectivo(usuario) != "superadmin"
    ):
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
    cambios = {}
    if payload.business_mode is not None:
        cambios["business_mode"] = payload.business_mode
    if not cambios:
        tienda = await get_db().negocios.find_one({"_id": ObjectId(tienda_id)})
    else:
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
    usuario: dict = Depends(require_owner_o_superadmin),
) -> dict:
    """El tipo de negocio solo lo cambia el Super Administrador (dueños 403)."""
    if rol_efectivo(usuario) != "superadmin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=(
                "El tipo de negocio solo lo puede cambiar soporte "
                "(Super Administrador)."
            ),
        )
    return await _actualizar_modo(payload, tienda_id)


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


def _precios(tienda: dict) -> dict:
    """Margen por defecto y redondeo comercial de la tienda."""
    try:
        multiplicador = float(tienda.get("default_price_multiplier") or 1.22)
    except (TypeError, ValueError):
        multiplicador = 1.22
    if multiplicador <= 0:
        multiplicador = 1.22
    return {
        "default_price_multiplier": round(multiplicador, 4),
        "round_sale_price": bool(tienda.get("round_sale_price", False)),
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
        **_precios(tienda),
        **await datos_suscripcion(tienda, str(tienda["_id"])),
    }


@router_stores.patch("/settings")
async def cambiar_settings(
    payload: StoreSettingsUpdate,
    tienda_id: str = Depends(get_current_tienda),
    usuario: dict = Depends(require_owner_o_superadmin),
) -> dict:
    """Actualiza región (dueño) y tipo de negocio (solo Super Admin)."""
    if not ObjectId.is_valid(tienda_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    if (
        payload.business_mode is not None
        and rol_efectivo(usuario) != "superadmin"
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=(
                "El tipo de negocio solo lo puede cambiar soporte "
                "(Super Administrador)."
            ),
        )
    cambios = {
        campo: getattr(payload, campo)
        for campo in REGIONALES
        if getattr(payload, campo) is not None
    }
    for campo in ("default_price_multiplier", "round_sale_price"):
        valor = getattr(payload, campo)
        if valor is not None:
            cambios[campo] = valor
    if payload.business_mode is not None:
        cambios["business_mode"] = payload.business_mode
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
        **_precios(tienda),
        **await datos_suscripcion(tienda, str(tienda["_id"])),
    }

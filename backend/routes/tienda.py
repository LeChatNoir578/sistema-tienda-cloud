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
from ..models import StoreConfigUpdate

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
    }


@router.patch("")
async def cambiar_tienda(
    payload: StoreConfigUpdate,
    tienda_id: str = Depends(get_current_tienda),
    _dueno: dict = Depends(require_owner),
) -> dict:
    """Cambia el modo del negocio (tienda o comida). Solo el dueño."""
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
    """Cambia entre Modo Tienda y Modo Comida (solo dueño)."""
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

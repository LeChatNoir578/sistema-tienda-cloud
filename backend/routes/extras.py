"""Importes (envases retornables) y Encargos (pedidos especiales)."""

from __future__ import annotations

from datetime import datetime, timezone

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, status

from ..database import get_db
from ..idempotencia import duplicado, recordar, respuesta_previa
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    identidad_usuario,
    object_id_or_400,
    require_modo_retail,
)
from ..models import (
    DepositoCreate,
    DepositoOut,
    EncargoCreate,
    EncargoOut,
    MensajeOut,
)
from ..serializers import doc_to_api


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


# ---------------------------------------------------------------------------
# Importes / envases
# ---------------------------------------------------------------------------
_depositos = APIRouter(
    dependencies=[Depends(get_current_user), Depends(require_modo_retail)]
)


@_depositos.get("", response_model=list[DepositoOut])
async def listar_importes(
    tienda_id: str = Depends(get_current_tienda),
) -> list[DepositoOut]:
    """Envases pendientes del negocio, del más reciente al más antiguo."""
    documentos = await (
        get_db()
        .deposits.find({"tienda_id": tienda_id})
        .sort("created_at", -1)
        .to_list(None)
    )
    return [DepositoOut(**doc_to_api(doc)) for doc in documentos]


@_depositos.post(
    "", response_model=DepositoOut, status_code=status.HTTP_201_CREATED
)
async def crear_importe(
    payload: DepositoCreate,
    tienda_id: str = Depends(get_current_tienda),
    usuario: dict = Depends(get_current_user),
) -> DepositoOut:
    """Registra envases dejados o prestados.

    Si el envase se prestó (`is_borrowed`), el dinero a regresar se guarda
    automáticamente en ``0.0``.
    """
    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await get_db().deposits.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(DepositoOut(**doc_to_api(doc), duplicate=True))

    creado_por, rol = identidad_usuario(usuario)
    documento = {
        "tienda_id": tienda_id,
        "name": payload.name,
        "bottles_count": payload.bottles_count,
        "is_borrowed": payload.is_borrowed,
        "refund_amount": 0.0 if payload.is_borrowed else round(payload.refund_amount, 2),
        "created_at": _ahora(),
        "created_by": creado_por,
        "created_by_role": rol,
        "client_tx_id": payload.client_tx_id,
    }
    resultado = await get_db().deposits.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    await recordar(
        tienda_id,
        payload.client_tx_id,
        "create_deposit",
        coleccion="deposits",
        doc_id=resultado.inserted_id,
    )
    return DepositoOut(**doc_to_api(documento))


@_depositos.delete("/{deposit_id}", response_model=MensajeOut)
async def entregar_importe(
    deposit_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Marca como entregado/devuelto: elimina el registro de la lista."""
    oid: ObjectId = object_id_or_400(deposit_id)
    eliminado = await get_db().deposits.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Importe no encontrado",
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Envases de '{eliminado.get('name', '')}' entregados",
        id=str(oid),
    )


# ---------------------------------------------------------------------------
# Encargos
# ---------------------------------------------------------------------------
_encargos = APIRouter(
    dependencies=[Depends(get_current_user), Depends(require_modo_retail)]
)


@_encargos.get("", response_model=list[EncargoOut])
async def listar_encargos(
    tienda_id: str = Depends(get_current_tienda),
) -> list[EncargoOut]:
    """Encargos pendientes, del más reciente al más antiguo."""
    documentos = await (
        get_db()
        .orders.find({"tienda_id": tienda_id})
        .sort("created_at", -1)
        .to_list(None)
    )
    return [EncargoOut(**doc_to_api(doc)) for doc in documentos]


@_encargos.post(
    "", response_model=EncargoOut, status_code=status.HTTP_201_CREATED
)
async def crear_encargo(
    payload: EncargoCreate,
    tienda_id: str = Depends(get_current_tienda),
    usuario: dict = Depends(get_current_user),
) -> EncargoOut:
    """Guarda un pedido especial con nombre y descripción."""
    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await get_db().orders.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(EncargoOut(**doc_to_api(doc), duplicate=True))

    creado_por, rol = identidad_usuario(usuario)
    documento = {
        "tienda_id": tienda_id,
        "name": payload.name,
        "description": payload.description,
        "created_at": _ahora(),
        "created_by": creado_por,
        "created_by_role": rol,
        "client_tx_id": payload.client_tx_id,
    }
    resultado = await get_db().orders.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    await recordar(
        tienda_id,
        payload.client_tx_id,
        "create_order",
        coleccion="orders",
        doc_id=resultado.inserted_id,
    )
    return EncargoOut(**doc_to_api(documento))


@_encargos.delete("/{order_id}", response_model=MensajeOut)
async def entregar_encargo(
    order_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Marca como entregado/listo: elimina el encargo de la lista."""
    oid: ObjectId = object_id_or_400(order_id)
    eliminado = await get_db().orders.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Encargo no encontrado",
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Encargo de '{eliminado.get('name', '')}' entregado",
        id=str(oid),
    )


router_deposits = APIRouter()
router_deposits.include_router(
    _depositos, prefix="/deposits", tags=["Importes / Envases"]
)
router_deposits_es = APIRouter()
router_deposits_es.include_router(
    _depositos, prefix="/importes", tags=["Importes / Envases"]
)

router_orders = APIRouter()
router_orders.include_router(_encargos, prefix="/orders", tags=["Encargos"])
router_orders_es = APIRouter()
router_orders_es.include_router(
    _encargos, prefix="/encargos", tags=["Encargos"]
)

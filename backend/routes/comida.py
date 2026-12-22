"""Modo Comida: menú del negocio y cuentas abiertas (mesas, llevar, domicilio)."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument

from ..database import get_db
from ..dependencies import (
    get_current_tienda,
    require_modo,
    get_current_user,
    nombre_empleado,
    object_id_or_400,
)
from ..models import (
    CheckoutPedido,
    CheckoutPedidoOut,
    FacturaItem,
    MenuItemCreate,
    MenuItemOut,
    MenuItemUpdate,
    MensajeOut,
    OpenOrderCreate,
    OpenOrderOut,
    OpenOrderUpdate,
    PedidoItem,
)
from ..serializers import doc_to_api
from ..ventas_service import registrar_cobro

logger = logging.getLogger("sistema_tienda.comida")


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


def _r(valor: Any) -> float:
    return round(float(valor or 0), 2)


# ---------------------------------------------------------------------------
# Menú
# ---------------------------------------------------------------------------
_menu = APIRouter(
    dependencies=[
        Depends(get_current_user),
        Depends(require_modo('food')),
    ]
)


def _menu_out(doc: dict[str, Any]) -> MenuItemOut:
    data = doc_to_api(doc) or {}
    return MenuItemOut(
        id=data.get("id", ""),
        name=data.get("name", ""),
        category=data.get("category", "General"),
        price=_r(data.get("price", 0)),
        cost=_r(data.get("cost", 0)),
        available=data.get("available", True) is not False,
        modifier_groups=data.get("modifier_groups", []),
        created_at=data.get("created_at"),
        updated_at=data.get("updated_at"),
    )


@_menu.get("", response_model=list[MenuItemOut])
async def listar_menu(
    category: Optional[str] = Query(default=None, max_length=60),
    tienda_id: str = Depends(get_current_tienda),
) -> list[MenuItemOut]:
    """Menú del negocio, opcionalmente filtrado por categoría."""
    filtro: dict[str, Any] = {"tienda_id": tienda_id}
    if category and category.strip():
        filtro["category"] = category.strip()
    documentos = await (
        get_db().menu_items.find(filtro).sort("category", 1).to_list(None)
    )
    return [_menu_out(doc) for doc in documentos]


@_menu.post(
    "", response_model=MenuItemOut, status_code=status.HTTP_201_CREATED
)
async def crear_menu_item(
    payload: MenuItemCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> MenuItemOut:
    ahora = _ahora()
    documento = {
        "tienda_id": tienda_id,
        "name": payload.name,
        "category": payload.category.strip() or "General",
        "price": _r(payload.price),
        "cost": _r(payload.cost),
        "available": payload.available,
        "modifier_groups": payload.modifier_groups,
        "created_at": ahora,
        "updated_at": ahora,
    }
    resultado = await get_db().menu_items.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _menu_out(documento)


@_menu.put("/{item_id}", response_model=MenuItemOut)
async def actualizar_menu_item(
    item_id: str,
    payload: MenuItemUpdate,
    tienda_id: str = Depends(get_current_tienda),
) -> MenuItemOut:
    oid: ObjectId = object_id_or_400(item_id)
    cambios: dict[str, Any] = {}
    for campo in (
        "name",
        "category",
        "price",
        "cost",
        "available",
        "modifier_groups",
    ):
        valor = getattr(payload, campo)
        if valor is not None:
            cambios[campo] = valor
    if not cambios:
        documento = await get_db().menu_items.find_one(
            {"_id": oid, "tienda_id": tienda_id}
        )
        if documento is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Platillo no encontrado",
            )
        return _menu_out(documento)

    cambios["updated_at"] = _ahora()
    actualizado = await get_db().menu_items.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id},
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Platillo no encontrado",
        )
    return _menu_out(actualizado)


@_menu.delete("/{item_id}", response_model=MensajeOut)
async def eliminar_menu_item(
    item_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    oid: ObjectId = object_id_or_400(item_id)
    eliminado = await get_db().menu_items.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Platillo no encontrado",
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Platillo '{eliminado.get('name', '')}' eliminado",
        id=str(oid),
    )


# ---------------------------------------------------------------------------
# Cuentas abiertas
# ---------------------------------------------------------------------------
_pedidos = APIRouter(
    dependencies=[
        Depends(get_current_user),
        Depends(require_modo('food')),
    ]
)


def _items_para_guardar(items: list[PedidoItem]) -> list[dict[str, Any]]:
    return [
        {
            "name": item.name,
            "quantity": item.quantity,
            "price": _r(item.price),
            "modifiers": [str(m) for m in item.modifiers],
            "notes": item.notes,
        }
        for item in items
    ]


def _subtotal(items: list[dict[str, Any]]) -> float:
    return _r(sum(item["quantity"] * item["price"] for item in items))


def _pedido_out(doc: dict[str, Any]) -> OpenOrderOut:
    data = doc_to_api(doc) or {}
    return OpenOrderOut(
        id=data.get("id", ""),
        order_type=data.get("order_type", "table"),
        label=data.get("label", ""),
        customer_name=data.get("customer_name"),
        customer_phone=data.get("customer_phone"),
        address=data.get("address"),
        pickup_time=data.get("pickup_time"),
        items=[PedidoItem(**item) for item in data.get("items", [])],
        kitchen_status=data.get("kitchen_status", "pending"),
        subtotal=_r(data.get("subtotal", 0)),
        total=_r(data.get("total", 0)),
        created_by=data.get("created_by"),
        created_at=data.get("created_at"),
        updated_at=data.get("updated_at"),
        cobrada=bool(data.get("cobrada", False)),
    )


@_pedidos.get("", response_model=list[OpenOrderOut])
async def listar_pedidos(
    order_type: Optional[str] = Query(default=None),
    kitchen_status: Optional[str] = Query(default=None),
    cobrada: bool = Query(default=False),
    tienda_id: str = Depends(get_current_tienda),
) -> list[OpenOrderOut]:
    """Cuentas abiertas (por defecto sólo las no cobradas)."""
    filtro: dict[str, Any] = {"tienda_id": tienda_id, "cobrada": cobrada}
    if order_type:
        filtro["order_type"] = order_type
    if kitchen_status:
        filtro["kitchen_status"] = kitchen_status
    documentos = await (
        get_db().open_orders.find(filtro).sort("created_at", 1).to_list(None)
    )
    return [_pedido_out(doc) for doc in documentos]


@_pedidos.post(
    "", response_model=OpenOrderOut, status_code=status.HTTP_201_CREATED
)
async def crear_pedido(
    payload: OpenOrderCreate,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> OpenOrderOut:
    """Abre una cuenta (mesa, para llevar o domicilio) con sus platillos."""
    ahora = _ahora()
    items = _items_para_guardar(payload.items)
    subtotal = _subtotal(items)
    documento = {
        "tienda_id": tienda_id,
        "order_type": payload.order_type,
        "label": payload.label,
        "customer_name": payload.customer_name,
        "customer_phone": payload.customer_phone,
        "address": payload.address,
        "pickup_time": payload.pickup_time,
        "items": items,
        "kitchen_status": "pending",
        "subtotal": subtotal,
        "total": subtotal,
        "cobrada": False,
        "created_by": nombre_empleado(usuario),
        "created_at": ahora,
        "updated_at": ahora,
    }
    resultado = await get_db().open_orders.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _pedido_out(documento)


@_pedidos.patch("/{order_id}", response_model=OpenOrderOut)
async def actualizar_pedido(
    order_id: str,
    payload: OpenOrderUpdate,
    tienda_id: str = Depends(get_current_tienda),
) -> OpenOrderOut:
    """Agrega platillos, cambia etiqueta o avanza el estado de cocina."""
    oid: ObjectId = object_id_or_400(order_id)
    db = get_db()
    actual = await db.open_orders.find_one({"_id": oid, "tienda_id": tienda_id})
    if actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cuenta no encontrada",
        )
    if actual.get("cobrada"):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="La cuenta ya fue cobrada",
        )

    cambios: dict[str, Any] = {"updated_at": _ahora()}
    for campo in (
        "label",
        "customer_name",
        "customer_phone",
        "address",
        "pickup_time",
        "kitchen_status",
    ):
        valor = getattr(payload, campo)
        if valor is not None:
            cambios[campo] = valor
    if payload.items is not None:
        items = _items_para_guardar(payload.items)
        subtotal = _subtotal(items)
        cambios["items"] = items
        cambios["subtotal"] = subtotal
        cambios["total"] = subtotal

    actualizado = await db.open_orders.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id},
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cuenta no encontrada",
        )
    return _pedido_out(actualizado)


@_pedidos.delete("/{order_id}", response_model=MensajeOut)
async def eliminar_pedido(
    order_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    oid: ObjectId = object_id_or_400(order_id)
    eliminado = await get_db().open_orders.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cuenta no encontrada",
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Cuenta '{eliminado.get('label', '')}' eliminada",
        id=str(oid),
    )


@_pedidos.post("/{order_id}/checkout", response_model=CheckoutPedidoOut)
async def cobrar_pedido(
    order_id: str,
    payload: CheckoutPedido,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> CheckoutPedidoOut:
    """Cierra la cuenta: crea la venta del día y la marca como cobrada."""
    oid: ObjectId = object_id_or_400(order_id)
    db = get_db()
    pedido = await db.open_orders.find_one({"_id": oid, "tienda_id": tienda_id})
    if pedido is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cuenta no encontrada",
        )
    if pedido.get("cobrada"):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="La cuenta ya fue cobrada",
        )

    items_pedido = pedido.get("items", [])
    if not items_pedido:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="La cuenta no tiene platillos",
        )

    factura_items = [
        FacturaItem(
            producto_id=None,
            nombre=(
                f"{item['name']}"
                + (
                    f" ({', '.join(item.get('modifiers', []))})"
                    if item.get("modifiers")
                    else ""
                )
            ),
            cantidad=int(item["quantity"]),
            precio_unitario=_r(item["price"]),
            is_free_item=True,
        )
        for item in items_pedido
    ]

    documento = await registrar_cobro(
        factura_items,
        usuario_id=str(usuario["_id"]),
        tienda_id=tienda_id,
        monto_recibido=payload.monto_recibido,
        entry_method="manual",
        created_by=nombre_empleado(usuario),
        created_by_role=str(usuario.get("role") or "owner"),
        order_type=pedido.get("order_type"),
    )

    await db.open_orders.update_one(
        {"_id": oid, "tienda_id": tienda_id},
        {
            "$set": {
                "cobrada": True,
                "cobrado_en": _ahora(),
                "invoice_id": str(documento["_id"]),
                "invoice_folio": documento.get("folio"),
                "updated_at": _ahora(),
            }
        },
    )

    return CheckoutPedidoOut(
        status="paid",
        order_id=str(oid),
        invoice_id=str(documento["_id"]),
        folio=str(documento.get("folio", "")),
        total=_r(documento.get("total", 0)),
        cambio=_r(documento.get("cambio", 0)),
    )


router_menu = APIRouter()
router_menu.include_router(_menu, prefix="/menu-items", tags=["Menú (Comida)"])

router_pedidos = APIRouter()
router_pedidos.include_router(
    _pedidos, prefix="/open-orders", tags=["Cuentas abiertas (Comida)"]
)

"""Modo Ferretería: cotizaciones y conversión a venta."""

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
    CotizacionCreate,
    CotizacionItem,
    CotizacionOut,
    CotizacionUpdate,
    FacturaItem,
    MensajeOut,
    ShelfCreate,
    ShelfOut,
    ShelfUpdate,
)
from ..serializers import doc_to_api
from ..ventas_service import registrar_cobro

logger = logging.getLogger("sistema_tienda.ferreteria")

router = APIRouter(
    prefix="/hardware-quotes",
    tags=["Ferretería · Cotizaciones"],
    dependencies=[Depends(get_current_user), Depends(require_modo('hardware'))],
)


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


def _r(valor: Any) -> float:
    return round(float(valor or 0), 2)


def _items(items: list[CotizacionItem]) -> tuple[list[dict[str, Any]], float]:
    """Normaliza renglones y calcula subtotales y total."""
    salida: list[dict[str, Any]] = []
    total = 0.0
    for item in items:
        subtotal = _r(
            item.subtotal
            if item.subtotal is not None
            else item.qty * item.unit_price
        )
        total += subtotal
        salida.append(
            {
                "item_id": item.item_id,
                "name": item.name,
                "size_spec": item.size_spec,
                "qty": round(float(item.qty), 3),
                "unit_type": item.unit_type,
                "unit_price": _r(item.unit_price),
                "subtotal": subtotal,
            }
        )
    return salida, _r(total)


def _cotizacion_out(doc: dict[str, Any]) -> CotizacionOut:
    data = doc_to_api(doc) or {}
    return CotizacionOut(
        id=data.get("id", ""),
        customer_name=data.get("customer_name"),
        customer_phone=data.get("customer_phone"),
        project_name=data.get("project_name"),
        items=[CotizacionItem(**item) for item in data.get("items", [])],
        total=_r(data.get("total", 0)),
        status=data.get("status", "pending"),
        created_at=data.get("created_at"),
        expires_at=data.get("expires_at"),
    )


@router.get("", response_model=list[CotizacionOut])
async def listar_cotizaciones(
    status_filtro: Optional[str] = Query(default=None, alias="status"),
    tienda_id: str = Depends(get_current_tienda),
) -> list[CotizacionOut]:
    """Cotizaciones de la tienda, más recientes primero."""
    filtro: dict[str, Any] = {"tienda_id": tienda_id}
    if status_filtro:
        filtro["status"] = status_filtro
    documentos = await (
        get_db()
        .hardware_quotes.find(filtro)
        .sort("created_at", -1)
        .to_list(None)
    )
    return [_cotizacion_out(doc) for doc in documentos]


@router.post(
    "", response_model=CotizacionOut, status_code=status.HTTP_201_CREATED
)
async def crear_cotizacion(
    payload: CotizacionCreate,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> CotizacionOut:
    """Guarda una cotización / presupuesto con sus renglones."""
    items, total = _items(payload.items)
    ahora = _ahora()
    documento = {
        "tienda_id": tienda_id,
        "customer_name": payload.customer_name,
        "customer_phone": payload.customer_phone,
        "project_name": payload.project_name,
        "items": items,
        "total": total,
        "status": "pending",
        "created_by": nombre_empleado(usuario),
        "created_at": ahora,
        "expires_at": payload.expires_at,
    }
    resultado = await get_db().hardware_quotes.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _cotizacion_out(documento)


@router.patch("/{quote_id}", response_model=CotizacionOut)
async def actualizar_cotizacion(
    quote_id: str,
    payload: CotizacionUpdate,
    tienda_id: str = Depends(get_current_tienda),
) -> CotizacionOut:
    """Edita cliente, proyecto, renglones o estado de la cotización."""
    oid: ObjectId = object_id_or_400(quote_id)
    cambios: dict[str, Any] = {}
    campos = payload.model_fields_set

    for campo in ("customer_name", "customer_phone", "project_name", "expires_at"):
        if campo in campos:
            cambios[campo] = getattr(payload, campo)
    if "status" in campos and payload.status is not None:
        cambios["status"] = payload.status
    if "items" in campos and payload.items is not None:
        items, total = _items(payload.items)
        cambios["items"] = items
        cambios["total"] = total

    if not cambios:
        documento = await get_db().hardware_quotes.find_one(
            {"_id": oid, "tienda_id": tienda_id}
        )
        if documento is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Cotización no encontrada",
            )
        return _cotizacion_out(documento)

    actualizado = await get_db().hardware_quotes.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id},
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cotización no encontrada",
        )
    return _cotizacion_out(actualizado)


@router.delete("/{quote_id}")
async def eliminar_cotizacion(
    quote_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> dict:
    oid: ObjectId = object_id_or_400(quote_id)
    eliminado = await get_db().hardware_quotes.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cotización no encontrada",
        )
    return {"ok": True, "mensaje": "Cotización eliminada", "id": str(oid)}


@router.post("/{quote_id}/convert-to-sale")
async def convertir_a_venta(
    quote_id: str,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> dict:
    """Convierte la cotización en venta: cobra, descuenta inventario y aprueba."""
    oid: ObjectId = object_id_or_400(quote_id)
    db = get_db()
    cotizacion = await db.hardware_quotes.find_one(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if cotizacion is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Cotización no encontrada",
        )
    if cotizacion.get("status") != "pending":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Esta cotización ya no está pendiente.",
        )

    items = cotizacion.get("items", [])
    if not items:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="La cotización no tiene renglones.",
        )

    # Renglones descriptivos, sin que registrar_cobro toque inventario:
    # el stock se ajusta abajo con las cantidades decimales exactas.
    factura_items = [
        FacturaItem(
            producto_id=None,
            nombre=(
                f"{item.get('name', '')}"
                + (f" {item.get('size_spec')}" if item.get("size_spec") else "")
                + f" · {item.get('qty', 1)} {item.get('unit_type', 'pza')}"
            )[:160],
            cantidad=1,
            precio_unitario=_r(item.get("subtotal", 0)),
            is_free_item=True,
        )
        for item in items
    ]

    monto_total = _r(cotizacion.get("total", 0))
    documento = await registrar_cobro(
        factura_items,
        usuario_id=str(usuario["_id"]),
        tienda_id=tienda_id,
        monto_recibido=monto_total,
        entry_method="manual",
        created_by=nombre_empleado(usuario),
        created_by_role=str(usuario.get("role") or "owner"),
    )

    # Descuenta inventario real (admite cantidades decimales).
    for item in items:
        item_id = str(item.get("item_id") or "")
        if not ObjectId.is_valid(item_id):
            continue
        try:
            await db.productos.update_one(
                {"_id": ObjectId(item_id), "tienda_id": tienda_id},
                {
                    "$inc": {"cantidad": -float(item.get("qty", 1))},
                    "$set": {"actualizado_en": _ahora()},
                },
            )
        except Exception:  # noqa: BLE001 - la venta ya quedó registrada
            logger.exception("No se pudo descontar el producto %s", item_id)

    await db.hardware_quotes.update_one(
        {"_id": oid, "tienda_id": tienda_id},
        {
            "$set": {
                "status": "approved",
                "invoice_id": str(documento["_id"]),
                "invoice_folio": documento.get("folio"),
                "approved_at": _ahora(),
            }
        },
    )

    return {
        "status": "approved",
        "invoice_id": str(documento["_id"]),
        "folio": documento.get("folio"),
        "total": _r(documento.get("total", 0)),
        "cambio": _r(documento.get("cambio", 0)),
    }


# ---------------------------------------------------------------------------
# Anaqueles / secciones personalizadas de ferretería
# ---------------------------------------------------------------------------
router_shelves = APIRouter(
    prefix="/hardware-shelves",
    tags=["Ferretería · Anaqueles"],
    dependencies=[Depends(get_current_user), Depends(require_modo('hardware'))],
)


def _shelf_out(doc: dict[str, Any]) -> ShelfOut:
    data = doc_to_api(doc) or {}
    return ShelfOut(
        id=data.get("id", ""),
        nombre=str(data.get("nombre", "")),
        creado_en=data.get("creado_en"),
        actualizado_en=data.get("actualizado_en"),
    )


def _shelf_key(nombre: str) -> str:
    return " ".join(nombre.split()).lower()


@router_shelves.get("", response_model=list[ShelfOut])
async def listar_anaqueles(
    tienda_id: str = Depends(get_current_tienda),
) -> list[ShelfOut]:
    """Anaqueles de la ferretería ordenados por nombre."""
    documentos = await (
        get_db()
        .hardware_shelves.find({"tienda_id": tienda_id})
        .sort([("nombre_key", 1), ("_id", 1)])
        .to_list(None)
    )
    return [_shelf_out(doc) for doc in documentos]


@router_shelves.post(
    "", response_model=ShelfOut, status_code=status.HTTP_201_CREATED
)
async def crear_anaquel(
    payload: ShelfCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> ShelfOut:
    """Crea un anaquel / sección para organizar el inventario."""
    db = get_db()
    clave = _shelf_key(payload.nombre)
    existe = await db.hardware_shelves.find_one(
        {"tienda_id": tienda_id, "nombre_key": clave}, {"_id": 1}
    )
    if existe is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un anaquel con ese nombre.",
        )
    ahora = _ahora()
    documento = {
        "tienda_id": tienda_id,
        "nombre": " ".join(payload.nombre.split()),
        "nombre_key": clave,
        "creado_en": ahora,
        "actualizado_en": ahora,
    }
    resultado = await db.hardware_shelves.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _shelf_out(documento)


@router_shelves.patch("/{shelf_id}", response_model=ShelfOut)
@router_shelves.put("/{shelf_id}", response_model=ShelfOut)
async def actualizar_anaquel(
    shelf_id: str,
    payload: ShelfUpdate,
    tienda_id: str = Depends(get_current_tienda),
) -> ShelfOut:
    """Renombra un anaquel sin tocar los productos asignados."""
    oid = object_id_or_400(shelf_id)
    if payload.nombre is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Escribe el nombre del anaquel.",
        )
    db = get_db()
    clave = _shelf_key(payload.nombre)
    repetido = await db.hardware_shelves.find_one(
        {
            "tienda_id": tienda_id,
            "nombre_key": clave,
            "_id": {"$ne": oid},
        },
        {"_id": 1},
    )
    if repetido is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un anaquel con ese nombre.",
        )
    actualizado = await db.hardware_shelves.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id},
        {
            "$set": {
                "nombre": " ".join(payload.nombre.split()),
                "nombre_key": clave,
                "actualizado_en": _ahora(),
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Anaquel no encontrado.",
        )
    return _shelf_out(actualizado)


@router_shelves.delete("/{shelf_id}", response_model=MensajeOut)
async def eliminar_anaquel(
    shelf_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Elimina el anaquel; los productos se conservan sin anaquel."""
    oid = object_id_or_400(shelf_id)
    db = get_db()
    eliminado = await db.hardware_shelves.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Anaquel no encontrado.",
        )
    await db.productos.update_many(
        {"tienda_id": tienda_id, "shelf_id": shelf_id},
        {"$set": {"shelf_id": None}},
    )
    return MensajeOut(
        ok=True,
        mensaje=f"Anaquel '{eliminado.get('nombre', '')}' eliminado",
        id=shelf_id,
    )

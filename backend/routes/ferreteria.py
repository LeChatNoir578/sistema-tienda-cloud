"""Modo Ferretería: cotizaciones y conversión a venta."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from pymongo import ReturnDocument

from ..database import get_db
from ..ferreteria_service import (
    clave_nombre,
    conteo_productos_por_anaquel,
    filtro_anaqueles,
    nombre_anaquel,
)
from ..dependencies import (
    get_current_modo,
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


def _entero(valor: Any, default: int = 0) -> int:
    try:
        return int(valor)
    except (TypeError, ValueError):
        return default


def _shelf_out(doc: dict[str, Any], product_count: int = 0) -> ShelfOut:
    nombre = nombre_anaquel(doc)
    codigo = str(doc.get("code") or doc.get("codigo") or "").strip() or None
    descripcion = (
        str(doc.get("description") or doc.get("descripcion") or "").strip()
        or None
    )
    return ShelfOut(
        id=str(doc.get("_id", "")),
        name=nombre,
        nombre=nombre,
        code=codigo,
        description=descripcion,
        sort_order=_entero(doc.get("sort_order", doc.get("orden")), 0),
        product_count=product_count,
        created_at=doc.get("created_at") or doc.get("creado_en"),
        updated_at=doc.get("updated_at") or doc.get("actualizado_en"),
    )


def _orden_anaquel(doc: dict[str, Any]) -> int:
    return _entero(doc.get("sort_order", doc.get("orden")), 0)


async def _anaqueles_tienda(tienda_id: str) -> list[dict[str, Any]]:
    documentos = await (
        get_db()
        .hardware_shelves.find(filtro_anaqueles(tienda_id))
        .to_list(None)
    )
    documentos.sort(
        key=lambda d: (
            _orden_anaquel(d),
            nombre_anaquel(d).casefold(),
            str(d.get("_id", "")),
        )
    )
    return documentos


@router_shelves.get("", response_model=list[ShelfOut])
async def listar_anaqueles(
    tienda_id: str = Depends(get_current_tienda),
) -> list[ShelfOut]:
    """Anaqueles de la ferretería con el número de productos asignados."""
    documentos = await _anaqueles_tienda(tienda_id)
    conteo = await conteo_productos_por_anaquel(
        tienda_id, [str(doc["_id"]) for doc in documentos]
    )
    return [
        _shelf_out(doc, conteo.get(str(doc["_id"]), 0))
        for doc in documentos
    ]


@router_shelves.post(
    "", response_model=ShelfOut, status_code=status.HTTP_201_CREATED
)
async def crear_anaquel(
    payload: ShelfCreate,
    request: Request,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> ShelfOut:
    """Crea un anaquel / sección para organizar el inventario.

    El negocio y el giro salen del JWT/sesión firmada, nunca del cuerpo:
    ``store_id`` y ``business_mode`` quedan persistidos en el documento y
    ``require_modo('hardware')`` ya validó que el giro sea Ferretería.
    """
    claims = getattr(request.state, "jwt_claims", None)
    claims = claims if isinstance(claims, dict) else {}
    store_id = str(
        claims.get("store_id") or claims.get("tienda_id") or ""
    ).strip()
    if not ObjectId.is_valid(store_id):
        store_id = tienda_id
    business_mode = str(claims.get("business_mode") or "").strip().lower()
    if business_mode not in {"retail", "food", "livestock", "hardware"}:
        business_mode = modo
    # La BD manda cuando el token pudiera estar desactualizado tras un
    # cambio de giro: nunca se guarda un modo distinto al validado.
    if business_mode != modo:
        business_mode = modo

    db = get_db()
    documentos = await _anaqueles_tienda(store_id)
    nombre = " ".join(payload.nombre.split())
    clave = clave_nombre(nombre)
    if any(clave_nombre(nombre_anaquel(d)) == clave for d in documentos):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un anaquel con ese nombre.",
        )
    orden = (
        payload.orden
        if payload.orden is not None
        else max((_orden_anaquel(d) for d in documentos), default=-1) + 1
    )
    ahora = _ahora()
    documento = {
        "tienda_id": store_id,
        "store_id": store_id,
        "business_mode": business_mode,
        "name": nombre,
        "nombre": nombre,
        "nombre_key": clave,
        "code": payload.codigo,
        "codigo": payload.codigo,
        "description": payload.descripcion,
        "descripcion": payload.descripcion,
        "sort_order": orden,
        "created_at": ahora,
        "creado_en": ahora,
        "updated_at": ahora,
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
    """Edita nombre, código, descripción u orden sin tocar productos."""
    oid = object_id_or_400(shelf_id)
    documentos = await _anaqueles_tienda(tienda_id)
    actual = next(
        (d for d in documentos if str(d.get("_id")) == shelf_id), None
    )
    if actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Anaquel no encontrado.",
        )

    campos = payload.model_fields_set
    cambios: dict[str, Any] = {}
    if "nombre" in campos:
        if payload.nombre is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Escribe el nombre del anaquel.",
            )
        nombre = " ".join(payload.nombre.split())
        clave = clave_nombre(nombre)
        if any(
            str(d.get("_id")) != shelf_id
            and clave_nombre(nombre_anaquel(d)) == clave
            for d in documentos
        ):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Ya existe un anaquel con ese nombre.",
            )
        cambios.update(
            {"name": nombre, "nombre": nombre, "nombre_key": clave}
        )
    if "codigo" in campos:
        cambios.update({"code": payload.codigo, "codigo": payload.codigo})
    if "descripcion" in campos:
        cambios.update(
            {
                "description": payload.descripcion,
                "descripcion": payload.descripcion,
            }
        )
    if "orden" in campos and payload.orden is not None:
        cambios["sort_order"] = payload.orden

    if not cambios:
        conteo = await conteo_productos_por_anaquel(tienda_id, [shelf_id])
        return _shelf_out(actual, conteo.get(shelf_id, 0))

    cambios.update({"updated_at": _ahora(), "actualizado_en": _ahora()})
    actualizado = await get_db().hardware_shelves.find_one_and_update(
        filtro_anaqueles(tienda_id, {"_id": oid}),
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Anaquel no encontrado.",
        )
    conteo = await conteo_productos_por_anaquel(tienda_id, [shelf_id])
    return _shelf_out(actualizado, conteo.get(shelf_id, 0))


@router_shelves.delete("/{shelf_id}", response_model=MensajeOut)
async def eliminar_anaquel(
    shelf_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Elimina el anaquel; los productos se conservan sin anaquel."""
    oid = object_id_or_400(shelf_id)
    db = get_db()
    eliminado = await db.hardware_shelves.find_one_and_delete(
        filtro_anaqueles(tienda_id, {"_id": oid})
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Anaquel no encontrado.",
        )
    resultado = await db.productos.update_many(
        {"tienda_id": tienda_id, "shelf_id": shelf_id},
        {"$set": {"shelf_id": None}},
    )
    nombre = nombre_anaquel(eliminado)
    return MensajeOut(
        ok=True,
        mensaje=(
            f"Anaquel '{nombre}' eliminado; "
            f"{resultado.modified_count} producto(s) quedaron sin anaquel"
        ),
        id=shelf_id,
    )

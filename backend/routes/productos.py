"""Rutas de inventario: productos y movimientos de stock."""

from __future__ import annotations

import logging
import re
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument
from pymongo.errors import DuplicateKeyError

from ..database import get_db
from ..dependencies import get_current_tienda, get_current_user, object_id_or_400
from ..models import (
    AjusteStock,
    MensajeOut,
    ProductoCreate,
    ProductoOut,
)
from ..serializers import doc_to_api

logger = logging.getLogger("sistema_tienda.productos")

router = APIRouter(
    prefix="/productos",
    tags=["Productos"],
    dependencies=[Depends(get_current_user)],
)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _texto_busqueda(payload: ProductoCreate) -> str:
    """Campo desnormalizado para buscar también dentro de las especificaciones."""
    partes: list[str] = [
        payload.nombre,
        payload.codigo_barras or "",
        payload.categoria,
    ]
    if isinstance(payload.especificaciones, dict):
        for clave, valor in payload.especificaciones.items():
            partes.extend([str(clave), str(valor)])
    elif payload.especificaciones:
        partes.append(str(payload.especificaciones))
    return " ".join(parte for parte in partes if parte).strip().lower()


async def _registrar_movimiento(
    producto_id: str,
    nombre_producto: str,
    tipo: str,
    cantidad: int,
    tienda_id: str,
) -> None:
    """Agrega un registro al historial de movimientos de inventario."""
    try:
        await get_db().movimientos_inventario.insert_one(
            {
                "tienda_id": tienda_id,
                "producto_id": producto_id,
                "nombre_producto": nombre_producto,
                "tipo": tipo,
                "cantidad": cantidad,
                "fecha": _now(),
            }
        )
    except Exception:  # noqa: BLE001 - el historial no debe tumbar la operación
        logger.exception("No se pudo registrar el movimiento de inventario")


@router.get("", response_model=list[ProductoOut])
async def listar_productos(
    q: Optional[str] = Query(
        default=None,
        max_length=120,
        description="Búsqueda en nombre, código de barras y especificaciones",
    ),
    tienda_id: str = Depends(get_current_tienda),
) -> list[ProductoOut]:
    """Lista los productos del negocio o filtra por texto."""
    productos = get_db().productos
    termino = (q or "").strip()
    filtro_tienda = {"tienda_id": tienda_id}

    if not termino:
        documentos = (
            await productos.find(filtro_tienda)
            .sort("actualizado_en", -1)
            .to_list(None)
        )
        return [ProductoOut(**doc_to_api(doc)) for doc in documentos]

    patron = re.escape(termino)
    filtro = {
        "$and": [
            filtro_tienda,
            {
                "$or": [
                    {"nombre": {"$regex": patron, "$options": "i"}},
                    {"codigo_barras": {"$regex": patron, "$options": "i"}},
                    {"busqueda": {"$regex": patron, "$options": "i"}},
                    {"especificaciones": {"$regex": patron, "$options": "i"}},
                ]
            },
        ]
    }
    documentos = (
        await productos.find(filtro).sort("actualizado_en", -1).to_list(None)
    )
    return [ProductoOut(**doc_to_api(doc)) for doc in documentos]


@router.get("/codigo/{codigo:path}", response_model=ProductoOut)
async def obtener_producto_por_codigo(
    codigo: str,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Busca un producto por su código de barras exacto.

    Se usa desde la consulta rápida de precio del Dashboard. Si el código no
    existe se responde 404 para que el frontend ofrezca darlo de alta con ese
    mismo código ya prellenado.
    """
    limpio = codigo.strip()
    if not limpio:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El código de barras no puede estar vacío",
        )

    productos = get_db().productos
    documento = await productos.find_one(
        {"tienda_id": tienda_id, "codigo_barras": limpio}
    )
    if documento is None:
        # Tolerancia a lectores que cambian mayúsculas/minúsculas (Code 39/128).
        patron = "^" + re.escape(limpio) + "$"
        documento = await productos.find_one(
            {
                "tienda_id": tienda_id,
                "codigo_barras": {"$regex": patron, "$options": "i"},
            }
        )

    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Producto no registrado para el código {limpio}",
        )
    return ProductoOut(**doc_to_api(documento))


@router.get("/{producto_id}", response_model=ProductoOut)
async def obtener_producto(
    producto_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Obtiene un producto puntual por su identificador."""
    oid = object_id_or_400(producto_id)
    documento = await get_db().productos.find_one(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Producto no encontrado",
        )
    return ProductoOut(**doc_to_api(documento))


@router.post("", response_model=ProductoOut, status_code=status.HTTP_201_CREATED)
async def crear_producto(
    payload: ProductoCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Crea un producto y registra la entrada inicial de inventario."""
    ahora = _now()
    documento = {
        "tienda_id": tienda_id,
        "nombre": payload.nombre,
        "codigo_barras": payload.codigo_barras,
        "cantidad": payload.cantidad,
        "precio_venta": round(float(payload.precio_venta), 2),
        "categoria": payload.categoria,
        "especificaciones": payload.especificaciones,
        "busqueda": _texto_busqueda(payload),
        "actualizado_en": ahora,
    }

    try:
        resultado = await get_db().productos.insert_one(documento)
    except DuplicateKeyError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un producto con ese código de barras",
        ) from exc

    documento["_id"] = resultado.inserted_id
    if payload.cantidad > 0:
        await _registrar_movimiento(
            producto_id=str(resultado.inserted_id),
            nombre_producto=payload.nombre,
            tipo="entrada",
            cantidad=payload.cantidad,
            tienda_id=tienda_id,
        )

    return ProductoOut(**doc_to_api(documento))


@router.patch("/{producto_id}/ajustar", response_model=ProductoOut)
async def ajustar_stock(
    producto_id: str,
    payload: AjusteStock,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Suma o resta stock de forma atómica con ``$inc``, sin bajar de cero."""
    oid = object_id_or_400(producto_id)
    productos = get_db().productos
    delta = payload.delta

    filtro: dict[str, Any] = {"_id": oid, "tienda_id": tienda_id}
    if delta < 0:
        filtro["cantidad"] = {"$gte": abs(delta)}

    actualizado = await productos.find_one_and_update(
        filtro,
        {
            "$inc": {"cantidad": delta},
            "$set": {"actualizado_en": _now()},
        },
        return_document=ReturnDocument.AFTER,
    )

    if actualizado is None:
        existe = await productos.find_one(
            {"_id": oid, "tienda_id": tienda_id}, {"_id": 1}
        )
        if existe is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Producto no encontrado",
            )
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Stock insuficiente: la cantidad no puede quedar en negativo",
        )

    await _registrar_movimiento(
        producto_id=str(oid),
        nombre_producto=actualizado["nombre"],
        tipo="entrada" if delta > 0 else "salida",
        cantidad=abs(delta),
        tienda_id=tienda_id,
    )

    return ProductoOut(**doc_to_api(actualizado))


@router.delete("/{producto_id}", response_model=MensajeOut)
async def eliminar_producto(
    producto_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Elimina un producto por ID. Los movimientos históricos se conservan."""
    oid: ObjectId = object_id_or_400(producto_id)
    eliminado = await get_db().productos.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )

    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Producto no encontrado",
        )

    return MensajeOut(
        ok=True,
        mensaje=f"Producto '{eliminado.get('nombre', '')}' eliminado correctamente",
        id=str(oid),
    )

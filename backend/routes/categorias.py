"""Catálogo de categorías de tienda: base fija + categorías creadas en la app."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, status
from pymongo.errors import DuplicateKeyError

from ..database import get_db
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    object_id_or_400,
)
from ..models import (
    CATEGORIA_GENERAL,
    CategoriaCreate,
    CategoriaEliminadaOut,
    CategoriaOut,
    CategoriaUsoOut,
    MensajeOut,
)
from ..serializers import doc_to_api

logger = logging.getLogger("sistema_tienda.categorias")

# Categoría destino cuando se elimina una categoría personalizada.
SIN_CATEGORIA = "Sin categoría"

_rutas = APIRouter(dependencies=[Depends(get_current_user)])

router = APIRouter()
router.include_router(_rutas, prefix="/categories", tags=["Categorías"])

# Alias en español para mantener la consistencia del resto de rutas.
router_es = APIRouter()
router_es.include_router(_rutas, prefix="/categorias", tags=["Categorías"])


def filtro_categorias(tienda_id: str) -> dict:
    """Categorías base (globales) + las propias de la tienda autenticada.

    Las categorías personalizadas nunca se exponen ni se modifican entre
    negocios distintos.
    """
    return {
        "$or": [
            {"base": True},
            {"tienda_id": tienda_id},
            # Categorías antiguas sin tienda asignada: solo lectura para no
            # perder las que ya usaban los negocios antes del aislamiento.
            {
                "base": {"$ne": True},
                "tienda_id": {"$exists": False},
            },
        ]
    }


@_rutas.get("", response_model=list[CategoriaOut])
async def listar_categorias(
    tienda_id: str = Depends(get_current_tienda),
) -> list[CategoriaOut]:
    """Categorías ordenadas alfabéticamente; ``General / Otros`` al final."""
    documentos = await (
        get_db().categories.find(filtro_categorias(tienda_id)).to_list(None)
    )
    items: list[CategoriaOut] = []
    for doc in documentos:
        data = doc_to_api(doc) or {}
        # Las categorías base/globales antiguas nunca se ofrecen para borrar.
        if data.get("base") is not True and data.get("tienda_id") != tienda_id:
            data["base"] = True
        items.append(CategoriaOut(**data))

    def clave(categoria: CategoriaOut) -> tuple[int, str]:
        es_general = 1 if categoria.nombre == CATEGORIA_GENERAL else 0
        return (es_general, categoria.nombre.casefold())

    return sorted(items, key=clave)


@_rutas.post(
    "", response_model=CategoriaOut, status_code=status.HTTP_201_CREATED
)
async def crear_categoria(
    payload: CategoriaCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> CategoriaOut:
    """Crea una categoría nueva; 409 si ya existe en esta tienda o es base."""
    db = get_db()
    nombre = payload.nombre
    nombre_lower = nombre.lower()

    existente = await db.categories.find_one(
        {
            "nombre_lower": nombre_lower,
            "tienda_id": tienda_id,
        }
    )
    if existente is None:
        existente = await db.categories.find_one(
            {"nombre_lower": nombre_lower, "base": True}
        )
    if existente is None:
        existente = await db.categories.find_one(
            {
                "nombre_lower": nombre_lower,
                "base": {"$ne": True},
                "tienda_id": {"$exists": False},
            }
        )
    if existente is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"La categoría '{existente['nombre']}' ya existe.",
        )

    documento = {
        "nombre": nombre,
        "nombre_lower": nombre_lower,
        "base": False,
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "creado_en": datetime.now(timezone.utc),
    }
    try:
        resultado = await db.categories.insert_one(documento)
    except DuplicateKeyError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"La categoría '{nombre}' ya existe.",
        ) from exc

    documento["_id"] = resultado.inserted_id
    return CategoriaOut(**doc_to_api(documento))


async def _contar(coleccion: Any, filtro: dict) -> int:
    """Cuenta documentos tolerando colecciones ausentes en pruebas."""
    if coleccion is None:
        return 0
    contador = getattr(coleccion, "count_documents", None)
    if contador is None:
        return 0
    try:
        return int(await contador(filtro) or 0)
    except Exception:  # noqa: BLE001 - el conteo es informativo
        logger.debug("No se pudo contar la categoría", exc_info=True)
        return 0


async def _mover_a_sin_categoria(
    coleccion: Any, filtro: dict, campo: str
) -> int:
    """Reasigna documentos de una categoría a ``Sin categoría`` en lote."""
    if coleccion is None:
        return 0
    actualizador = getattr(coleccion, "update_many", None)
    if actualizador is None:
        return 0
    resultados = await actualizador(filtro, {"$set": {campo: SIN_CATEGORIA}})
    return int(getattr(resultados, "modified_count", 0) or 0)


@_rutas.get("/{category_id}/usage", response_model=CategoriaUsoOut)
async def uso_categoria(
    category_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> CategoriaUsoOut:
    """Cuenta productos/platillos de la tienda que usan esta categoría."""
    oid = object_id_or_400(category_id)
    db = get_db()
    documento = await db.categories.find_one(
        {"_id": oid, "base": {"$ne": True}, "tienda_id": tienda_id}
    )
    if documento is None:
        documento = await db.categories.find_one({"_id": oid, "base": True})
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Categoría no encontrada",
        )
    nombre = str(documento.get("nombre") or "")
    productos = await _contar(
        getattr(db, "productos", None),
        {"tienda_id": tienda_id, "categoria": nombre},
    )
    platillos = await _contar(
        getattr(db, "menu_items", None),
        {"tienda_id": tienda_id, "category": nombre},
    )
    return CategoriaUsoOut(
        id=str(oid),
        nombre=nombre,
        productos=productos,
        platillos=platillos,
        total=productos + platillos,
    )


@_rutas.delete("/{category_id}", response_model=CategoriaEliminadaOut)
async def eliminar_categoria(
    category_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> CategoriaEliminadaOut:
    """Elimina una categoría personalizada propia (las base se conservan).

    Los productos/platillos que la usaban se reasignan a ``Sin categoría`` con
    ``update_many`` en una sola operación, para no dejar referencias rotas.
    """
    oid = object_id_or_400(category_id)
    db = get_db()

    filtro = {"_id": oid, "base": {"$ne": True}, "tienda_id": tienda_id}
    documento = await db.categories.find_one(filtro)
    if documento is None:
        base = await db.categories.find_one({"_id": oid, "base": True})
        if base is not None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Las categorías base no se pueden eliminar.",
            )
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Categoría no encontrada",
        )
    await db.categories.delete_one(filtro)

    nombre = str(documento.get("nombre") or "")
    reasignados = 0
    if nombre:
        productos_db = getattr(db, "productos", None)
        menu_db = getattr(db, "menu_items", None)
        if productos_db is not None:
            reasignados += await _mover_a_sin_categoria(
                productos_db,
                {"tienda_id": tienda_id, "categoria": nombre},
                "categoria",
            )
        if menu_db is not None:
            reasignados += await _mover_a_sin_categoria(
                menu_db,
                {"tienda_id": tienda_id, "category": nombre},
                "category",
            )

    if reasignados:
        mensaje = (
            f"Categoría '{nombre}' eliminada. "
            f"{reasignados} producto(s) movido(s) a '{SIN_CATEGORIA}'."
        )
    else:
        mensaje = f"Categoría '{nombre}' eliminada."
    return CategoriaEliminadaOut(
        ok=True,
        mensaje=mensaje,
        id=str(oid),
        productos_reasignados=reasignados,
    )

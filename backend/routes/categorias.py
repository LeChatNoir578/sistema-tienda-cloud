"""Catálogo de categorías de tienda: base fija + categorías creadas en la app."""

from __future__ import annotations

import logging
from datetime import datetime, timezone

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, status
from pymongo.errors import DuplicateKeyError

from ..database import get_db
from ..dependencies import get_current_user, object_id_or_400
from ..models import CATEGORIA_GENERAL, CategoriaCreate, CategoriaOut, MensajeOut
from ..serializers import doc_to_api

logger = logging.getLogger("sistema_tienda.categorias")

_rutas = APIRouter(dependencies=[Depends(get_current_user)])

router = APIRouter()
router.include_router(_rutas, prefix="/categories", tags=["Categorías"])

# Alias en español para mantener la consistencia del resto de rutas.
router_es = APIRouter()
router_es.include_router(_rutas, prefix="/categorias", tags=["Categorías"])


@_rutas.get("", response_model=list[CategoriaOut])
async def listar_categorias() -> list[CategoriaOut]:
    """Categorías ordenadas alfabéticamente; ``General / Otros`` al final."""
    documentos = await get_db().categories.find({}).to_list(None)
    items = [CategoriaOut(**doc_to_api(doc)) for doc in documentos]

    def clave(categoria: CategoriaOut) -> tuple[int, str]:
        es_general = 1 if categoria.nombre == CATEGORIA_GENERAL else 0
        return (es_general, categoria.nombre.casefold())

    return sorted(items, key=clave)


@_rutas.post(
    "", response_model=CategoriaOut, status_code=status.HTTP_201_CREATED
)
async def crear_categoria(payload: CategoriaCreate) -> CategoriaOut:
    """Crea una categoría nueva; 409 si ya existe (sin distinguir mayúsculas)."""
    db = get_db()
    nombre = payload.nombre
    nombre_lower = nombre.lower()

    existente = await db.categories.find_one({"nombre_lower": nombre_lower})
    if existente is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"La categoría '{existente['nombre']}' ya existe.",
        )

    documento = {
        "nombre": nombre,
        "nombre_lower": nombre_lower,
        "base": False,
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


@_rutas.delete("/{category_id}", response_model=MensajeOut)
async def eliminar_categoria(category_id: str) -> MensajeOut:
    """Elimina una categoría personalizada (las base se conservan)."""
    oid: ObjectId = object_id_or_400(category_id)
    db = get_db()
    documento = await db.categories.find_one({"_id": oid})
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Categoría no encontrada",
        )
    if documento.get("base"):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Las categorías base no se pueden eliminar.",
        )
    await db.categories.delete_one({"_id": oid})
    return MensajeOut(
        ok=True,
        mensaje=f"Categoría '{documento.get('nombre', '')}' eliminada",
        id=str(oid),
    )


"""Utilidades compartidas de Ferretería: anaqueles y aislamiento."""

from __future__ import annotations

from typing import Any, Optional

from .database import get_db

MODO_HARDWARE = "hardware"


def filtro_tienda(tienda_id: str) -> dict[str, Any]:
    """Tienda autenticada; acepta documentos antiguos que sólo tienen
    ``tienda_id`` sin mezclar los que ya tienen otro ``store_id``."""
    return {
        "$or": [
            {"store_id": tienda_id},
            {"store_id": {"$exists": False}, "tienda_id": tienda_id},
            {"store_id": None, "tienda_id": tienda_id},
            {"store_id": "", "tienda_id": tienda_id},
        ]
    }


def filtro_modo_hardware() -> dict[str, Any]:
    """Modo Ferretería; los documentos antiguos sin giro se conservan."""
    return {
        "$or": [
            {"business_mode": MODO_HARDWARE},
            {"business_mode": {"$exists": False}},
            {"business_mode": None},
            {"business_mode": ""},
        ]
    }


def filtro_anaqueles(
    tienda_id: str, extra: Optional[dict[str, Any]] = None
) -> dict[str, Any]:
    """Filtro estricto por tienda y modo Ferretería para anaqueles."""
    filtro: dict[str, Any] = {
        "$and": [filtro_tienda(tienda_id), filtro_modo_hardware()]
    }
    if extra:
        filtro["$and"].append(extra)
    return filtro


def clave_nombre(nombre: Any) -> str:
    """Clave para no repetir anaqueles con el mismo nombre."""
    return " ".join(str(nombre or "").split()).casefold()


def nombre_anaquel(doc: dict[str, Any]) -> str:
    return str(doc.get("name") or doc.get("nombre") or "").strip()


async def conteo_productos_por_anaquel(
    tienda_id: str, shelf_ids: list[str]
) -> dict[str, int]:
    """Productos asignados a cada anaquel en una sola agregación."""
    ids = [str(x) for x in shelf_ids if x]
    if not ids:
        return {}
    pipeline = [
        {"$match": {"tienda_id": tienda_id, "shelf_id": {"$in": ids}}},
        {"$group": {"_id": "$shelf_id", "total": {"$sum": 1}}},
    ]
    filas = await get_db().productos.aggregate(pipeline).to_list(None)
    return {str(fila["_id"]): int(fila.get("total", 0)) for fila in filas}

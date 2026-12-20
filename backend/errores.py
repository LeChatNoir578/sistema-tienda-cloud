"""Registro acotado de errores del backend para el panel de administración."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Optional

from .database import get_db

logger = logging.getLogger("sistema_tienda.errores")

MAX_ERRORES = 200


async def registrar_error(
    *,
    mensaje: str,
    ruta: str,
    metodo: str,
    detalle: Optional[str] = None,
) -> None:
    """Guarda el error y conserva solo los últimos MAX_ERRORES."""
    try:
        db = get_db()
        await db.error_logs.insert_one(
            {
                "mensaje": mensaje[:500],
                "ruta": ruta,
                "metodo": metodo,
                "detalle": (detalle or "")[:3000],
                "created_at": datetime.now(timezone.utc),
            }
        )
        antiguos = await (
            db.error_logs.find({})
            .sort("created_at", -1)
            .skip(MAX_ERRORES)
            .to_list(None)
        )
        if antiguos:
            await db.error_logs.delete_many(
                {"_id": {"$in": [doc["_id"] for doc in antiguos]}}
            )
    except Exception:  # noqa: BLE001
        logger.exception("No se pudo registrar el error en MongoDB")

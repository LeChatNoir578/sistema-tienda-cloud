"""Idempotencia de movimientos offline por `client_tx_id`."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from pymongo.errors import DuplicateKeyError

from .database import get_db

logger = logging.getLogger("sistema_tienda.idempotencia")


async def respuesta_previa(
    tienda_id: str, client_tx_id: Optional[str]
) -> Optional[dict[str, Any]]:
    """Devuelve el registro previo de una operación ya aplicada o ``None``."""
    if not client_tx_id:
        return None
    return await get_db().sync_tx.find_one(
        {"tienda_id": tienda_id, "client_tx_id": client_tx_id}
    )


async def recordar(
    tienda_id: str,
    client_tx_id: Optional[str],
    tipo: str,
    *,
    coleccion: Optional[str] = None,
    doc_id: Any = None,
    resultado: Optional[dict[str, Any]] = None,
) -> None:
    """Registra la operación para no repetirla (índice único por tienda + id)."""
    if not client_tx_id:
        return
    try:
        await get_db().sync_tx.insert_one(
            {
                "tienda_id": tienda_id,
                "client_tx_id": client_tx_id,
                "tipo": tipo,
                "coleccion": coleccion,
                "doc_id": doc_id,
                "resultado": resultado,
                "creado_en": datetime.now(timezone.utc),
            }
        )
    except DuplicateKeyError:
        # Otra petición idéntica ganó la carrera: nada que duplicar.
        logger.info("client_tx_id %s ya registrado", client_tx_id)


def duplicado(modelo: Any):
    """Respuesta 200 OK para una operación ya aplicada (`duplicate: true`)."""
    from fastapi.encoders import jsonable_encoder
    from fastapi.responses import JSONResponse

    contenido = (
        modelo.model_dump(mode="json")
        if hasattr(modelo, "model_dump")
        else modelo
    )
    return JSONResponse(status_code=200, content=jsonable_encoder(contenido))

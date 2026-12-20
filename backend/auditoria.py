"""Registro de auditoría de acciones sensibles."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId

from .database import get_db
from .dependencies import identidad_usuario

logger = logging.getLogger("sistema_tienda.auditoria")


async def registrar_auditoria(
    action: str,
    *,
    actor: Optional[dict[str, Any]] = None,
    store_id: Optional[str] = None,
    store_name: Optional[str] = None,
    details: Optional[dict[str, Any]] = None,
) -> None:
    """Guarda quién hizo qué y cuándo (nunca tumba la operación principal)."""
    db = get_db()
    actor_name = "Sistema"
    actor_role = "system"

    if actor is not None:
        actor_name, actor_role = identidad_usuario(actor)
        if not store_id:
            store_id = str(actor.get("tienda_id") or "")

    if store_name is None and store_id and ObjectId.is_valid(store_id):
        tienda = await db.negocios.find_one(
            {"_id": ObjectId(store_id)}, {"nombre": 1}
        )
        store_name = (tienda or {}).get("nombre")

    try:
        await db.audit_logs.insert_one(
            {
                "store_id": store_id,
                "store_name": store_name,
                "actor_name": actor_name,
                "actor_role": actor_role,
                "action": action,
                "details": details or {},
                "created_at": datetime.now(timezone.utc),
            }
        )
    except Exception:  # noqa: BLE001 - la auditoría no debe romper la acción
        logger.exception("No se pudo registrar la auditoría %s", action)

"""Acceso por suscripción: prueba, plan activo, vencido y vitalicio."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import Request, status

from .database import DEFAULT_TENANT_ID, get_db

ESTADOS = {"trial", "active", "expired", "lifetime"}
METODOS_LECTURA = {"GET", "HEAD", "OPTIONS"}
LIMITE_PRUEBA = 10


class SuscripcionError(Exception):
    """Error 402 con un cuerpo exacto (detail + límite si aplica)."""

    status_code = status.HTTP_402_PAYMENT_REQUIRED

    def __init__(self, payload: dict[str, Any]):
        self.payload = payload
        super().__init__(str(payload.get("detail") or "suscripción"))


def ahora() -> datetime:
    return datetime.now(timezone.utc)


def fecha_utc(valor: Any) -> Optional[datetime]:
    """Normaliza datetime/ISO-8601 a UTC con zona horaria."""
    if valor is None or valor == "":
        return None
    fecha: Optional[datetime] = None
    if isinstance(valor, datetime):
        fecha = valor
    elif isinstance(valor, str):
        try:
            fecha = datetime.fromisoformat(valor.strip().replace("Z", "+00:00"))
        except ValueError:
            return None
    if fecha is None:
        return None
    if fecha.tzinfo is None:
        fecha = fecha.replace(tzinfo=timezone.utc)
    return fecha.astimezone(timezone.utc)


def limite_prueba(tienda: dict[str, Any]) -> int:
    valor = tienda.get("free_item_limit", LIMITE_PRUEBA)
    try:
        return max(0, int(valor))
    except (TypeError, ValueError):
        return LIMITE_PRUEBA


def estado_efectivo(tienda: dict[str, Any]) -> str:
    """Estado guardado, salvo que un plan activo ya haya vencido."""
    estado = str(tienda.get("subscription_status") or "lifetime").strip()
    if estado not in ESTADOS:
        estado = "lifetime"
    if estado == "active":
        expira = fecha_utc(tienda.get("subscription_expires_at"))
        if expira is not None and expira <= ahora():
            return "expired"
    return estado


def modo_tienda(tienda: dict[str, Any]) -> str:
    modo = str(tienda.get("business_mode") or "retail").strip()
    return modo if modo in {"retail", "food", "livestock", "hardware"} else "retail"


async def contar_registros(tienda_id: str, modo: str) -> int:
    """Registros principales del negocio para su giro actual."""
    db = get_db()
    if modo == "food":
        return await db.menu_items.count_documents({"tienda_id": tienda_id})
    if modo == "livestock":
        return await db.livestock.count_documents({"tienda_id": tienda_id})
    if modo == "hardware":
        return await db.productos.count_documents(
            {"tienda_id": tienda_id, "modulo": "hardware"}
        )
    return await db.productos.count_documents(
        {
            "tienda_id": tienda_id,
            "$or": [
                {"modulo": "retail"},
                {"modulo": {"$exists": False}},
                {"modulo": None},
            ],
        }
    )


async def datos_suscripcion(
    tienda: dict[str, Any], tienda_id: Optional[str] = None
) -> dict[str, Any]:
    """Campos listos para la API (estado, límite, vencimiento y conteo)."""
    estado = estado_efectivo(tienda)
    total = (
        await contar_registros(tienda_id, modo_tienda(tienda))
        if tienda_id
        else 0
    )
    return {
        "subscription_status": estado,
        "free_item_limit": limite_prueba(tienda),
        "subscription_expires_at": fecha_utc(
            tienda.get("subscription_expires_at")
        ),
        "subscription_record_count": total,
        "last_payment_at": fecha_utc(tienda.get("last_payment_at")),
        "last_payment_notes": tienda.get("last_payment_notes"),
    }


def _es_creacion_principal(ruta: str, modo: str) -> bool:
    """Rutas que crean el registro principal de cada giro."""
    ruta = (ruta or "").rstrip("/")
    productos = {
        "/api/v1/productos",
        "/api/v1/products",
        "/api/v1/productos/express",
        "/api/v1/products/express",
    }
    if modo in {"retail", "hardware"}:
        return ruta in productos
    if modo == "food":
        return ruta == "/api/v1/menu-items"
    if modo == "livestock":
        return ruta == "/api/v1/livestock"
    return False


async def check_store_access(
    usuario: dict[str, Any], request: Request, rol: str
) -> None:
    """Aplica prueba, plan vencido y modo vitalicio a cada petición.

    Se ejecuta desde ``get_current_user`` para cubrir todos los routers
    protegidos sin repetir la lógica en cada endpoint.
    """
    if rol == "superadmin":
        return
    tienda_id = str(
        usuario.get("tienda_id")
        or usuario.get("store_id")
        or DEFAULT_TENANT_ID
    ).strip()
    if not ObjectId.is_valid(tienda_id):
        return
    db = get_db()
    tienda = await db.negocios.find_one({"_id": ObjectId(tienda_id)})
    if tienda is None:
        return

    # estado_efectivo devuelve expired si un plan activo ya venció.
    estado = estado_efectivo(tienda)
    if estado == "expired" and tienda.get("subscription_status") != "expired":
        await db.negocios.update_one(
            {"_id": ObjectId(tienda_id)},
            {"$set": {"subscription_status": "expired"}},
        )

    if estado == "lifetime":
        return

    if estado == "expired":
        if request.method not in METODOS_LECTURA:
            raise SuscripcionError({"detail": "subscription_expired"})
        return

    if estado == "active":
        return

    # Prueba gratuita: sólo limita la creación del registro principal.
    if request.method != "POST":
        return
    modo = modo_tienda(tienda)
    if not _es_creacion_principal(request.url.path, modo):
        return
    limite = limite_prueba(tienda)
    total = await contar_registros(tienda_id, modo)
    if total >= limite:
        raise SuscripcionError(
            {"detail": "trial_limit_reached", "limit": limite}
        )

"""Acceso por suscripción: vista previa, plan activo, vencido y vitalicio."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import Request, status

from .database import DEFAULT_TENANT_ID, get_db

ESTADOS = {"preview", "active", "expired", "lifetime"}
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
    """Estado guardado, salvo que un plan activo ya haya vencido.

    ``lifetime`` es terminal: nunca vence, aunque la tienda tenga una fecha
    de vencimiento vieja o inválida guardada por error.
    """
    estado = str(tienda.get("subscription_status") or "lifetime").strip()
    if estado not in ESTADOS:
        estado = "lifetime"
    if estado == "lifetime":
        return "lifetime"
    if estado == "active":
        expira = fecha_utc(tienda.get("subscription_expires_at"))
        if expira is not None and expira <= ahora():
            return "expired"
    return estado


def dias_restantes(expira: Any) -> Optional[int]:
    """Días de calendario hasta el vencimiento (0 = vence hoy).

    Puede ser negativo si ya pasó; la UI sólo avisa entre 0 y 3.
    """
    fecha = fecha_utc(expira)
    if fecha is None:
        return None
    return (fecha.date() - ahora().date()).days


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
    """Campos listos para la API (estado, límite, vencimiento y conteo).

    Una tienda vitalicia nunca reporta vencimiento ni días restantes, así la
    app jamás muestra alertas de cobro para ``lifetime``.
    """
    estado = estado_efectivo(tienda)
    total = (
        await contar_registros(tienda_id, modo_tienda(tienda))
        if tienda_id
        else 0
    )
    vitalicio = estado == "lifetime"
    expira = (
        None
        if vitalicio
        else fecha_utc(tienda.get("subscription_expires_at"))
    )
    restantes = (
        None
        if vitalicio
        else dias_restantes(tienda.get("subscription_expires_at"))
    )
    return {
        "subscription_status": estado,
        "free_item_limit": limite_prueba(tienda),
        "subscription_expires_at": expira,
        "days_remaining": restantes,
        "subscription_record_count": total,
        "last_payment_at": fecha_utc(tienda.get("last_payment_at")),
        "last_payment_notes": tienda.get("last_payment_notes"),
    }


async def check_store_write_access(
    usuario: dict[str, Any], request: Request, rol: str
) -> None:
    """Aplica vista previa, plan vencido y modo vitalicio a cada petición.

    Se ejecuta desde ``get_current_user`` para cubrir todos los routers
    protegidos sin repetir la lógica en cada endpoint. La tienda y el rol
    salen del usuario autenticado en el servidor, nunca del body/query.
    """
    if rol == "superadmin":
        return
    ruta = request.url.path.rstrip("/")
    # Herramientas gratuitas que no escriben en la tienda: transcribir voz y
    # armar una nota de proveedor. El rate limit de IA sigue protegiendo Groq.
    if ruta in {
        "/api/v1/voice/transcribe",
        "/api/v1/voice/agent",
        "/api/v1/supplier-notes/parse-voice",
    }:
        # Lectura/interpretación con IA: no escribe en la tienda. Las
        # acciones de escritura se confirman en /voice/agent/confirm (POST),
        # que sí queda bloqueado con 402 para preview/expired.
        return
    # El panel /admin valida el rol por su cuenta: un no-superadmin debe
    # recibir 403, no el 402 de suscripción.
    if request.url.path.startswith("/api/v1/admin"):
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

    estado = estado_efectivo(tienda)
    if estado == "lifetime":
        # Blindaje del estado vitalicio: nunca se vence, nunca se modifica
        # en MongoDB y nunca responde 402, sin importar la fecha guardada.
        return
    guardado = str(tienda.get("subscription_status") or "").strip()
    if estado == "expired" and guardado != "expired":
        # Un plan activo cuya fecha ya pasó queda vencido en MongoDB.
        await db.negocios.update_one(
            {"_id": ObjectId(tienda_id)},
            {"$set": {"subscription_status": "expired"}},
        )

    if estado in {"preview", "expired"} and (
        request.method not in METODOS_LECTURA
    ):
        raise SuscripcionError(
            {"detail": "subscription_required", "status": estado}
        )

"""Utilidades de fecha y hora en la zona horaria de la tienda."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Optional
from zoneinfo import ZoneInfo

try:  # En Linux (Render) siempre existe /usr/share/zoneinfo.
    TIENDA_TZ = ZoneInfo("America/Mexico_City")
except Exception:  # noqa: BLE001 - respaldo fijo, México ya no aplica DST.
    TIENDA_TZ = timezone(timedelta(hours=-6), name="America/Mexico_City")


def zona(tz_nombre: Optional[str] = None):
    """Zona horaria de la tienda con respaldo a la de México."""
    if tz_nombre:
        try:
            return ZoneInfo(tz_nombre)
        except Exception:  # noqa: BLE001 - nombre inválido o sin tzdata
            pass
    return TIENDA_TZ


def ahora_local(tz_nombre: Optional[str] = None) -> datetime:
    """Devuelve la fecha y hora actual en la zona de la tienda."""
    return datetime.now(zona(tz_nombre))


def localizar(momento: datetime, tz_nombre: Optional[str] = None) -> datetime:
    """Convierte un datetime (UTC o sin zona) a la zona de la tienda."""
    if momento.tzinfo is None:
        momento = momento.replace(tzinfo=timezone.utc)
    return momento.astimezone(zona(tz_nombre))


def etiquetas_fecha(
    momento: Optional[datetime] = None,
    tz_nombre: Optional[str] = None,
) -> dict[str, str]:
    """Calcula las etiquetas de corte local usadas por los reportes.

    ``dia_str`` sirve para cortes diarios, ``semana_iso`` para semanas
    (lunes a domingo) y ``mes_str`` para cortes mensuales.
    """
    local = (
        localizar(momento, tz_nombre)
        if momento is not None
        else ahora_local(tz_nombre)
    )
    anio, semana, _ = local.isocalendar()
    return {
        "dia_str": local.strftime("%Y-%m-%d"),
        "semana_iso": f"{anio}-W{semana:02d}",
        "mes_str": local.strftime("%Y-%m"),
    }

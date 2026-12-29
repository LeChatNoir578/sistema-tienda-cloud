"""Países soportados y valores regionales por defecto.

El campo ``country`` de una tienda es un código ISO de dos letras. Los
documentos antiguos sin el campo se interpretan como ``MX`` para conservar
exactamente el comportamiento previo.
"""

from __future__ import annotations

from typing import Any, Final

DEFAULT_COUNTRY: Final = "MX"

COUNTRY_CODES: Final = ("MX", "GT", "SV", "HN", "CR", "PA", "NI", "BO", "PY")

COUNTRY_DEFAULTS: Final[dict[str, dict[str, str]]] = {
    "MX": {
        "currency_code": "MXN",
        "currency_symbol": "$",
        "country_phone_code": "52",
        "timezone": "America/Mexico_City",
    },
    "GT": {
        "currency_code": "GTQ",
        "currency_symbol": "Q",
        "country_phone_code": "502",
        "timezone": "America/Guatemala",
    },
    "SV": {
        "currency_code": "USD",
        "currency_symbol": "$",
        "country_phone_code": "503",
        "timezone": "America/El_Salvador",
    },
    "HN": {
        "currency_code": "HNL",
        "currency_symbol": "L",
        "country_phone_code": "504",
        "timezone": "America/Tegucigalpa",
    },
    "CR": {
        "currency_code": "CRC",
        "currency_symbol": "₡",
        "country_phone_code": "506",
        "timezone": "America/Costa_Rica",
    },
    "PA": {
        "currency_code": "USD",
        "currency_symbol": "$",
        "country_phone_code": "507",
        "timezone": "America/Panama",
    },
    "NI": {
        "currency_code": "NIO",
        "currency_symbol": "C$",
        "country_phone_code": "505",
        "timezone": "America/Managua",
    },
    "BO": {
        "currency_code": "BOB",
        "currency_symbol": "Bs.",
        "country_phone_code": "591",
        "timezone": "America/La_Paz",
    },
    "PY": {
        "currency_code": "PYG",
        "currency_symbol": "₲",
        "country_phone_code": "595",
        "timezone": "America/Asuncion",
    },
}


def normalizar_country(value: Any) -> str:
    """Devuelve un código soportado; cualquier valor inválido cae a ``MX``."""
    codigo = str(value or "").strip().upper()
    return codigo if codigo in COUNTRY_DEFAULTS else DEFAULT_COUNTRY


def defaults_country(country: Any) -> dict[str, str]:
    """Valores regionales por defecto del país indicado."""
    return dict(COUNTRY_DEFAULTS[normalizar_country(country)])


def regionales_de_tienda(tienda: dict[str, Any] | None) -> dict[str, str]:
    """Regionales efectivos de una tienda, tolerando documentos antiguos.

    Si la tienda no tiene ``country`` (documentos previos a multi-país) se
    asume ``MX``. Los valores personalizados guardados en la tienda tienen
    prioridad sobre los defaults del país.
    """
    doc = tienda or {}
    country = normalizar_country(doc.get("country"))
    base = COUNTRY_DEFAULTS[country]
    return {
        "country": country,
        "language": str(doc.get("language") or "es"),
        "currency_code": str(doc.get("currency_code") or base["currency_code"]),
        "currency_symbol": str(
            doc.get("currency_symbol") or base["currency_symbol"]
        ),
        "country_phone_code": str(
            doc.get("country_phone_code") or base["country_phone_code"]
        ),
        "timezone": str(doc.get("timezone") or base["timezone"]),
    }

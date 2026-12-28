"""Utilidades para el código de barras de productos (`barcode`).

Los documentos viejos guardaban el código en ``codigo_barras``; se conserva
el fallback de lectura y la migración los escribe siempre en ``barcode``.
"""

from __future__ import annotations

from typing import Any, Optional


def normalizar_barcode(valor: Any) -> Optional[str]:
    """Normaliza el valor a ``str`` (nunca número) y lo recorta."""
    if valor is None:
        return None
    if not isinstance(valor, str):
        valor = str(valor)
    valor = valor.strip()
    return valor or None


def get_barcode(doc: Optional[dict[str, Any]]) -> Optional[str]:
    """Lee ``barcode`` con fallback al legado ``codigo_barras``."""
    if not doc:
        return None
    valor = doc.get("barcode")
    if valor is None or valor == "":
        valor = doc.get("codigo_barras")
    return normalizar_barcode(valor)

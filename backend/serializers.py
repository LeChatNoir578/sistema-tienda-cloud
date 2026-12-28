"""Utilidades de serialización entre documentos de Mongo y JSON."""

from __future__ import annotations

from typing import Any, Optional


def doc_to_api(document: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
    """Convierte ``_id`` en ``id`` y elimina campos internos de agregación."""
    if document is None:
        return None
    data = dict(document)
    # Documentos viejos guardaban el código en ``codigo_barras``.
    if "codigo_barras" in data and "barcode" not in data:
        data["barcode"] = data.pop("codigo_barras")
    object_id = data.pop("_id", None)
    if object_id is not None:
        data["id"] = str(object_id)
    data.pop("_spec_text", None)
    data.pop("busqueda", None)
    return data


def docs_to_api(documents: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Aplica :func:`doc_to_api` a una lista de documentos."""
    return [doc_to_api(document) for document in documents]  # type: ignore[misc]

"""Creador de notas de proveedor (texto/voz) para compartir con la tienda."""

from __future__ import annotations

import logging
from typing import Any, Optional

from fastapi import APIRouter, Depends, HTTPException, status

from .. import config
from ..dependencies import get_current_user
from ..models import (
    SupplierNoteItemOut,
    SupplierNoteParseOut,
    SupplierNoteVoiceRequest,
)
from .notas_proveedor import _groq_json

logger = logging.getLogger("sistema_tienda.notas_suplidor")

router = APIRouter(
    prefix="/supplier-notes",
    tags=["Notas de proveedor (creador)"],
    dependencies=[Depends(get_current_user)],
)

PROMPT = (
    "Eres un asistente de proveedores. Recibes una frase con varios productos "
    "y devuelves SOLO un objeto JSON:\n"
    '{"supplier_name": texto o null, "items": ['
    '{"name": texto, "quantity": número, "unit_cost": número, '
    '"suggested_price": número o null}]}\n'
    "Reglas: quantity por defecto 1; unit_cost es el precio unitario de "
    "compra; suggested_price sólo si se menciona. Conserva TODOS los "
    "renglones aunque falte algún dato y no inventes precios. No incluyas "
    "subtotales ni total (los calcula el servidor)."
)


def _texto(valor: Any) -> Optional[str]:
    if valor is None:
        return None
    limpio = " ".join(str(valor).split())
    return limpio or None


def _numero(valor: Any, defecto: float = 0) -> float:
    if valor is None or valor == "":
        return defecto
    try:
        limpio = str(valor).replace(",", ".").replace("$", "").strip()
        return round(float(limpio), 4)
    except (TypeError, ValueError):
        return defecto


def _numero_opcional(valor: Any) -> Optional[float]:
    if valor is None or valor == "":
        return None
    try:
        limpio = str(valor).replace(",", ".").replace("$", "").strip()
        return round(float(limpio), 4)
    except (TypeError, ValueError):
        return None


@router.post("/parse-voice", response_model=SupplierNoteParseOut)
async def parse_voice(
    payload: SupplierNoteVoiceRequest,
) -> SupplierNoteParseOut:
    """Interpreta una lista dictada y calcula subtotales y total."""
    texto = payload.text.strip()
    if not texto:
        logger.warning(
            "Nota de proveedor rechazada (400): campo=text motivo=texto_vacio"
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Dicta o escribe la lista de productos.",
        )
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )
    mensajes = [
        {"role": "system", "content": PROMPT},
        {"role": "user", "content": texto[:8000]},
    ]
    datos = await _groq_json(mensajes, config.GROQ_CHAT_MODEL)

    items: list[SupplierNoteItemOut] = []
    for bruto in (datos.get("items") or [])[:100]:
        if not isinstance(bruto, dict):
            continue
        nombre = " ".join(str(bruto.get("name") or "").split())
        if not nombre:
            continue
        cantidad = max(0.0, _numero(bruto.get("quantity"), 1))
        costo = max(0.0, _numero(bruto.get("unit_cost"), 0))
        items.append(
            SupplierNoteItemOut(
                name=nombre,
                quantity=cantidad,
                unit_cost=costo,
                suggested_price=_numero_opcional(
                    bruto.get("suggested_price")
                ),
                subtotal=round(cantidad * costo, 2),
            )
        )

    return SupplierNoteParseOut(
        supplier_name=_texto(datos.get("supplier_name")),
        items=items,
        total=round(sum(i.subtotal for i in items), 2),
    )

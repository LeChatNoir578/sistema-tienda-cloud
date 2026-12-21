"""Dictado de voz: transcripción con Groq Whisper desde el backend.

El audio se envía a Groq con la clave del servidor (nunca al navegador) y se
usa el vocabulario de la tienda como `prompt` para reconocer marcas y nombres
exactos de productos.
"""

from __future__ import annotations

import logging
from typing import Optional

import httpx
from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status

from .. import config
from ..database import get_db
from ..dependencies import get_current_tienda, get_current_user

logger = logging.getLogger("sistema_tienda.voz")

router = APIRouter(
    prefix="/voice",
    tags=["Dictado de voz"],
    dependencies=[Depends(get_current_user)],
)

GROQ_URL = "https://api.groq.com/openai/v1/audio/transcriptions"
EXTENSIONES = {"webm", "m4a", "wav", "ogg", "mp3", "mp4", "mpeg", "mpga"}
MAX_BYTES = 10 * 1024 * 1024  # 10 MB: un dictado de 15 s pesa mucho menos.


async def _prompt_tienda(tienda_id: str, limite: int = 100) -> str:
    """Nombres de productos de la tienda para sesgar el reconocimiento."""
    documentos = (
        await get_db()
        .productos.find(
            {"tienda_id": tienda_id},
            {"nombre": 1},
        )
        .sort("nombre", 1)
        .limit(limite)
        .to_list(None)
    )
    nombres = [
        str(doc.get("nombre", "")).strip() for doc in documentos
    ]
    texto = ", ".join(n for n in nombres if n)
    return texto[:800]


async def _llamar_groq(
    *,
    contenido: bytes,
    nombre_archivo: str,
    tipo: str,
    language: Optional[str],
    prompt: str,
) -> str:
    """Llama a la API de Groq y devuelve el texto transcrito."""
    datos = {
        "model": config.GROQ_MODELO,
        "response_format": "json",
    }
    if language in {"es", "en", "ur"}:
        datos["language"] = language
    if prompt:
        datos["prompt"] = prompt

    async with httpx.AsyncClient(timeout=60) as client:
        respuesta = await client.post(
            GROQ_URL,
            headers={"Authorization": f"Bearer {config.GROQ_API_KEY}"},
            data=datos,
            files={"file": (nombre_archivo, contenido, tipo)},
        )
    if respuesta.status_code != 200:
        logger.warning(
            "Groq respondió %s: %s",
            respuesta.status_code,
            respuesta.text[:300],
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender el audio. Intenta de nuevo.",
        )
    try:
        return str(respuesta.json().get("text", "")).strip()
    except Exception:  # noqa: BLE001
        return ""


@router.post("/transcribe")
async def transcribir(
    file: UploadFile = File(..., description="Audio .webm/.m4a/.wav/.ogg"),
    language: Optional[str] = Form(default=None),
    tienda_id: str = Depends(get_current_tienda),
) -> dict[str, str]:
    """Transcribe un dictado corto con Whisper y el vocabulario de la tienda."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )

    extension = (file.filename or "").rsplit(".", 1)[-1].lower()
    if file.filename and "." in file.filename and extension not in EXTENSIONES:
        raise HTTPException(
            status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            detail="Formato de audio no soportado.",
        )

    contenido = await file.read()
    if not contenido:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El audio llegó vacío.",
        )
    if len(contenido) > MAX_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="El audio es demasiado largo.",
        )

    prompt = await _prompt_tienda(tienda_id)
    try:
        texto = await _llamar_groq(
            contenido=contenido,
            nombre_archivo=file.filename or "audio.webm",
            tipo=file.content_type or "audio/webm",
            language=language,
            prompt=prompt,
        )
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El dictado tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001 - red caída / DNS
        logger.exception("No se pudo transcribir el audio")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo transcribir el audio. Intenta de nuevo.",
        ) from exc

    return {"text": texto}

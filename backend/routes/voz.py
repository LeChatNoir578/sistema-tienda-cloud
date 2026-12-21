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
from ..models import VoiceParseProduct, VoiceParsedProduct

logger = logging.getLogger("sistema_tienda.voz")

router = APIRouter(
    prefix="/voice",
    tags=["Dictado de voz"],
    dependencies=[Depends(get_current_user)],
)

GROQ_URL = "https://api.groq.com/openai/v1/audio/transcriptions"
GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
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


async def _modelo_disponible(
    client: httpx.AsyncClient,
    headers: dict,
    actual: str,
    *,
    audio: bool = False,
) -> Optional[str]:
    """Busca un modelo válido en Groq si el configurado ya no existe."""
    try:
        respuesta = await client.get(
            "https://api.groq.com/openai/v1/models", headers=headers
        )
        if respuesta.status_code != 200:
            return None
        ids = [str(m.get("id", "")) for m in respuesta.json().get("data", [])]
    except Exception:  # noqa: BLE001
        return None

    if audio:
        preferidos = ("whisper-large-v3-turbo", "whisper-large-v3")
    else:
        preferidos = (
            "llama-3.1-8b-instant",
            "llama-3.3-70b-versatile",
            "openai/gpt-oss-20b",
            "gemma2-9b-it",
        )
    for modelo in preferidos:
        if modelo in ids and modelo != actual:
            return modelo
    for modelo in ids:
        if modelo == actual:
            continue
        if audio and "whisper" in modelo:
            return modelo
        if not audio and not any(
            x in modelo for x in ("whisper", "tts", "guard")
        ):
            return modelo
    return None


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

    headers = {"Authorization": f"Bearer {config.GROQ_API_KEY}"}
    async with httpx.AsyncClient(timeout=60) as client:
        respuesta = await client.post(
            GROQ_URL,
            headers=headers,
            data=datos,
            files={"file": (nombre_archivo, contenido, tipo)},
        )
        if respuesta.status_code == 404:
            # El modelo configurado ya no existe: usa uno disponible.
            alterno = await _modelo_disponible(
                client, headers, datos["model"], audio=True
            )
            if alterno:
                datos["model"] = alterno
                logger.info("whisper: usando modelo %s", alterno)
                respuesta = await client.post(
                    GROQ_URL,
                    headers=headers,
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
            detail=_detalle_groq(
                respuesta.status_code,
                "No se pudo entender el audio. Intenta de nuevo.",
            ),
        )
    try:
        return str(respuesta.json().get("text", "")).strip()
    except Exception:  # noqa: BLE001
        return ""


def _detalle_groq(codigo: int, generico: str) -> str:
    """Mensaje claro según la respuesta de Groq (sin datos sensibles)."""
    if codigo in (401, 403):
        return "La clave de voz del servidor no es válida (401)."
    if codigo == 429:
        return "El servicio de voz está ocupado (429). Intenta en un momento."
    if codigo == 400:
        return f"El servicio de voz rechazó el audio ({codigo})."
    return f"{generico} ({codigo})"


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


async def _llamar_groq_chat(texto: str, categorias: list[str]) -> dict:
    """Extrae los datos del producto en JSON con un modelo ligero de Groq."""
    lista_categorias = (
        ", ".join(categorias) if categorias else "inventa una breve si aplica"
    )
    sistema = (
        "Eres un asistente de una tienda. Recibes una frase dictada en voz "
        "alta y devuelves SOLO un objeto JSON con las claves: name (nombre "
        "del producto), category, price (número, 0 si no se dijo), quantity "
        "(entero, 0 si no se dijo) y specifications (texto breve o vacío). "
        f"Categorías existentes: {lista_categorias}. "
        "No agregues explicaciones ni texto fuera del JSON."
    )
    headers = {"Authorization": f"Bearer {config.GROQ_API_KEY}"}
    cuerpo = {
        "model": config.GROQ_CHAT_MODEL,
        "messages": [
            {"role": "system", "content": sistema},
            {"role": "user", "content": texto},
        ],
        "response_format": {"type": "json_object"},
        "temperature": 0,
    }
    async with httpx.AsyncClient(timeout=45) as client:
        respuesta = await client.post(GROQ_CHAT_URL, headers=headers, json=cuerpo)
        if respuesta.status_code == 404:
            alterno = await _modelo_disponible(
                client, headers, cuerpo["model"]
            )
            if alterno:
                cuerpo["model"] = alterno
                logger.info("chat: usando modelo %s", alterno)
                respuesta = await client.post(
                    GROQ_CHAT_URL, headers=headers, json=cuerpo
                )
    if respuesta.status_code != 200:
        logger.warning(
            "Groq chat respondió %s: %s",
            respuesta.status_code,
            respuesta.text[:300],
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=_detalle_groq(
                respuesta.status_code,
                "No se pudo entender el producto. Intenta de nuevo.",
            ),
        )
    import json

    contenido = respuesta.json()["choices"][0]["message"]["content"]
    return json.loads(contenido)


@router.post("/parse-product", response_model=VoiceParsedProduct)
async def parse_product(
    payload: VoiceParseProduct,
    tienda_id: str = Depends(get_current_tienda),
) -> VoiceParsedProduct:
    """Convierte una transcripción en los campos del formulario de producto."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )

    categorias = [c for c in payload.categories if c.strip()]
    if not categorias:
        documentos = await get_db().categories.find({}, {"nombre": 1}).to_list(None)
        categorias = [str(d.get("nombre", "")) for d in documentos]

    try:
        datos = await _llamar_groq_chat(payload.text, categorias)
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El dictado tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar el producto")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender el producto. Intenta de nuevo.",
        ) from exc

    nombre = str(datos.get("name") or "").strip()
    categoria = str(datos.get("category") or "").strip()
    if categorias and categoria:
        coincidencia = next(
            (c for c in categorias if c.strip().lower() == categoria.lower()),
            None,
        )
        if coincidencia:
            categoria = coincidencia
    try:
        precio = max(float(datos.get("price") or 0), 0.0)
    except (TypeError, ValueError):
        precio = 0.0
    try:
        cantidad = max(int(datos.get("quantity") or 0), 0)
    except (TypeError, ValueError):
        cantidad = 0

    return VoiceParsedProduct(
        name=nombre,
        category=categoria,
        price=round(precio, 2),
        quantity=cantidad,
        specifications=str(datos.get("specifications") or "").strip(),
    )

"""Dictado de voz: transcripción con Groq Whisper desde el backend.

El audio se envía a Groq con la clave del servidor (nunca al navegador) y se
usa el vocabulario de la tienda como `prompt` para reconocer marcas y nombres
exactos de productos.
"""

from __future__ import annotations

import ast
import logging
import math
import re
import unicodedata
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

import httpx
from bson import ObjectId
from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status
from pymongo import ReturnDocument
from pymongo.errors import DuplicateKeyError

from .. import config
from ..auditoria import registrar_auditoria
from ..barcodes import normalizar_barcode
from ..database import get_db
from ..dependencies import (
    filtro_modo,
    get_current_modo,
    get_current_tienda,
    get_current_user,
    identidad_usuario,
    require_modo,
)
from ..ferreteria_service import (
    clave_nombre,
    filtro_anaqueles,
    nombre_anaquel,
)
from ..models import (
    FoodAssistantOut,
    LivestockAnimalAI,
    LivestockAssistantOut,
    LivestockSupplyAI,
    VoiceParseLivestock,
    FoodIngredientAI,
    FoodMenuItemAI,
    FoodOrderAI,
    FoodOrderItemAI,
    HardwareAssistantOut,
    HardwareItemAI,
    HardwareNewProductAI,
    VoiceParseHardware,
    VoiceParseFood,
    VoiceParseProduct,
    VoiceParsedProduct,
    VoiceAgentAction,
    VoiceAgentConfirmOut,
    VoiceAgentConfirmRequest,
    VoiceAgentRequest,
    VoiceAgentResponse,
    FacturaItem,
    CATEGORIA_GENERAL,
)
from ..tz import ahora_local
from ..ventas_service import registrar_cobro
from .categorias import filtro_categorias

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


def _mime_audio(nombre_archivo: str, content_type: Optional[str]) -> str:
    """Tipo MIME seguro para Groq aunque el navegador mande octet-stream.

    El nombre de archivo (generado por la app según el contenedor grabado)
    es la fuente más confiable; los navegadores móviles suelen mandar
    ``application/octet-stream`` o alias como ``audio/x-m4a``.
    """
    mapa = {
        "webm": "audio/webm",
        "m4a": "audio/mp4",
        "mp4": "audio/mp4",
        "wav": "audio/wav",
        "ogg": "audio/ogg",
        "mp3": "audio/mpeg",
        "mpeg": "audio/mpeg",
        "mpga": "audio/mpeg",
    }
    extension = (nombre_archivo or "").rsplit(".", 1)[-1].lower()
    if "." in (nombre_archivo or "") and extension in mapa:
        return mapa[extension]
    tipo = str(content_type or "").split(";")[0].strip().lower()
    alias = {
        "audio/x-m4a": "audio/mp4",
        "audio/m4a": "audio/mp4",
        "audio/x-wav": "audio/wav",
        "audio/wave": "audio/wav",
        "audio/x-pn-wav": "audio/wav",
        "audio/x-ogg": "audio/ogg",
        "audio/x-mpeg": "audio/mpeg",
        "audio/mp4a-latm": "audio/mp4",
    }
    tipo = alias.get(tipo, tipo)
    if tipo in {
        "audio/webm",
        "audio/mp4",
        "audio/wav",
        "audio/ogg",
        "audio/mpeg",
    }:
        return tipo
    return "audio/webm"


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
        logger.warning(
            "Transcripción rechazada (400): campo=file motivo=audio_vacio "
            "filename=%s content_type=%s bytes=%s",
            file.filename,
            file.content_type,
            len(contenido),
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                "El audio llegó vacío. Mantén presionado Hablar un momento "
                "y vuelve a intentar."
            ),
        )
    if len(contenido) > MAX_BYTES:
        logger.warning(
            "Transcripción rechazada (413): campo=file motivo=demasiado_largo "
            "bytes=%s",
            len(contenido),
        )
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="El audio es demasiado largo.",
        )

    prompt = await _prompt_tienda(tienda_id)
    nombre_archivo = file.filename or "audio.webm"
    try:
        texto = await _llamar_groq(
            contenido=contenido,
            nombre_archivo=nombre_archivo,
            tipo=_mime_audio(nombre_archivo, file.content_type),
            language=(language or "").strip().lower() or None,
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
    return await _chat_json(
        texto,
        sistema,
        "No se pudo entender el producto. Intenta de nuevo.",
    )


async def _chat_json(
    texto: str,
    sistema: str,
    generico: str,
    history: Optional[list[dict[str, str]]] = None,
) -> dict:
    """Pide un objeto JSON al modelo de chat (con respaldo de modelo)."""
    limpio = str(texto or "").strip()
    if not limpio:
        logger.warning(
            "Dictado rechazado (400): campo=text motivo=texto_vacio"
        )
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El texto dictado está vacío. Intenta de nuevo.",
        )
    texto = limpio
    headers = {"Authorization": f"Bearer {config.GROQ_API_KEY}"}
    mensajes: list[dict[str, str]] = [
        {"role": "system", "content": sistema}
    ]
    for turno in history or []:
        if not isinstance(turno, dict):
            continue
        rol = str(turno.get("role") or "user").strip().lower()
        if rol not in ("user", "assistant"):
            rol = "user"
        contenido = str(turno.get("content") or "").strip()
        if contenido:
            mensajes.append({"role": rol, "content": contenido[:1200]})
    mensajes.append({"role": "user", "content": texto})
    cuerpo = {
        "model": config.GROQ_CHAT_MODEL,
        "messages": mensajes,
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
            detail=_detalle_groq(respuesta.status_code, generico),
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
        documentos = await (
            get_db()
            .categories.find(filtro_categorias(tienda_id), {"nombre": 1})
            .to_list(None)
        )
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


async def _contexto_comida(tienda_id: str) -> tuple[str, str, str]:
    """Nombres actuales de menú, cuentas abiertas e insumos."""
    db = get_db()
    menu = await (
        db.menu_items.find({"tienda_id": tienda_id}, {"name": 1, "category": 1, "price": 1})
        .limit(80)
        .to_list(None)
    )
    pedidos = await (
        db.open_orders.find(
            {"tienda_id": tienda_id, "cobrada": False},
            {"label": 1, "order_type": 1, "items.name": 1},
        )
        .limit(40)
        .to_list(None)
    )
    insumos = await (
        db.ranch_supplies.find({"tienda_id": tienda_id}, {"name": 1, "unit": 1})
        .limit(80)
        .to_list(None)
    )

    menu_txt = ", ".join(
        f"{m.get('name')} ({m.get('category', 'General')} ${m.get('price', 0)})"
        for m in menu
    ) or "(vacío)"
    pedidos_txt = "; ".join(
        f"{o.get('label')} [{o.get('order_type', 'table')}]: "
        + ", ".join(i.get("name", "") for i in o.get("items", []))
        for o in pedidos
    ) or "(ninguna)"
    insumos_txt = ", ".join(
        f"{i.get('name')} ({i.get('unit', 'pza')})" for i in insumos
    ) or "(vacío)"
    return menu_txt, pedidos_txt, insumos_txt


@router.post("/parse-food", response_model=FoodAssistantOut)
async def parse_food(
    payload: VoiceParseFood,
    tienda_id: str = Depends(get_current_tienda),
    _modo: dict = Depends(require_modo("food")),
) -> FoodAssistantOut:
    """Interpreta una frase libre y devuelve la intención estructurada de comida."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )

    menu_txt, pedidos_txt, insumos_txt = await _contexto_comida(tienda_id)
    sistema = (
        "Eres el asistente de un restaurante/fonda. Recibes una frase del "
        "personal y devuelves SOLO un objeto JSON con esta forma exacta: "
        '{"action": "create_order|add_to_order|create_menu_item|update_ingredient", '
        '"order": {"order_type": "table|takeout|delivery" o null, "label": texto '
        'o null, "customer_name": texto o null, "customer_phone": texto o null, '
        '"items": [{"name": texto, "quantity": entero, "modifiers": [texto], '
        '"notes": texto}]}, "menu_item": {"name": texto o null, "category": '
        'texto o null, "price": número o null, "cost": número o null}, '
        '"ingredient": {"name": texto o null, "unit": texto o null, "delta": '
        "número o null}}. "
        "Reglas: deja en null lo que NO se mencionó y no inventes datos. Usa "
        "create_order para un pedido nuevo, add_to_order si se agrega a una "
        "cuenta existente, create_menu_item para dar de alta/editar un platillo "
        "y update_ingredient para registrar o surtir insumos (delta positivo al "
        "surtir, negativo al usar). Normaliza 'mesa 3' a label 'Mesa 3' y "
        "order_type 'table'. "
        f"Menú actual: {menu_txt}. "
        f"Cuentas abiertas: {pedidos_txt}. "
        f"Insumos: {insumos_txt}."
    )

    try:
        datos = await _chat_json(
            payload.text,
            sistema,
            "No se pudo entender el pedido. Intenta de nuevo.",
        )
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El asistente tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar el pedido")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender el pedido. Intenta de nuevo.",
        ) from exc

    accion = str(datos.get("action") or "create_order").strip()
    if accion not in (
        "create_order",
        "add_to_order",
        "create_menu_item",
        "update_ingredient",
    ):
        accion = "create_order"

    def _texto(valor: Any) -> Optional[str]:
        if valor is None:
            return None
        limpio = str(valor).strip()
        return limpio or None

    def _numero(valor: Any) -> Optional[float]:
        try:
            return round(float(valor), 2) if valor is not None else None
        except (TypeError, ValueError):
            return None

    order_raw = datos.get("order") if isinstance(datos.get("order"), dict) else {}
    tipo = _texto(order_raw.get("order_type"))
    if tipo not in ("table", "takeout", "delivery"):
        tipo = None
    items = []
    for item in (order_raw.get("items") or [])[:50]:
        if not isinstance(item, dict):
            continue
        nombre = _texto(item.get("name"))
        if nombre is None:
            continue
        items.append(
            FoodOrderItemAI(
                name=nombre,
                quantity=max(int(item.get("quantity") or 1), 1),
                modifiers=[
                    str(m) for m in (item.get("modifiers") or []) if str(m).strip()
                ],
                notes=str(item.get("notes") or "").strip(),
            )
        )
    order = FoodOrderAI(
        order_type=tipo,
        label=_texto(order_raw.get("label")),
        customer_name=_texto(order_raw.get("customer_name")),
        customer_phone=_texto(order_raw.get("customer_phone")),
        items=items,
    ) if any([tipo, order_raw.get("label"), items]) else None

    menu_raw = datos.get("menu_item") if isinstance(datos.get("menu_item"), dict) else {}
    menu_item = FoodMenuItemAI(
        name=_texto(menu_raw.get("name")),
        category=_texto(menu_raw.get("category")),
        price=_numero(menu_raw.get("price")),
        cost=_numero(menu_raw.get("cost")),
    ) if any(v is not None for v in menu_raw.values()) else None

    ing_raw = datos.get("ingredient") if isinstance(datos.get("ingredient"), dict) else {}
    ingredient = FoodIngredientAI(
        name=_texto(ing_raw.get("name")),
        unit=_texto(ing_raw.get("unit")),
        delta=_numero(ing_raw.get("delta")),
    ) if any(v is not None for v in ing_raw.values()) else None

    return FoodAssistantOut(
        action=accion,
        order=order,
        menu_item=menu_item,
        ingredient=ingredient,
    )


def _normalizar_texto(valor: Any) -> str:
    texto = str(valor or "").strip().casefold()
    texto = unicodedata.normalize("NFKD", texto)
    texto = "".join(c for c in texto if not unicodedata.combining(c))
    return re.sub(r"\s+", " ", texto)


def _filtro_livestock(tienda_id: str) -> dict[str, Any]:
    """Tienda + modo Ganado; los animales antiguos sin giro se conservan."""
    return {
        "$and": [
            {"tienda_id": tienda_id},
            {
                "$or": [
                    {"business_mode": "livestock"},
                    {"business_mode": {"$exists": False}},
                    {"business_mode": None},
                    {"business_mode": ""},
                ]
            },
        ]
    }


async def _candidatos_padres(tienda_id: str) -> list[dict[str, Any]]:
    """Animales del mismo rancho para emparejar madre/padre dictados."""
    return await (
        get_db()
        .livestock.find(
            _filtro_livestock(tienda_id),
            {"tag_id": 1, "species": 1, "breed": 1, "sex": 1},
        )
        .limit(500)
        .to_list(None)
    )


def _emparejar_anaquel(
    anaqueles: list[dict[str, Any]], texto: Optional[str]
) -> Optional[str]:
    """Empareja el anaquel dictado por id, nombre, código o coincidencia."""
    consulta = _normalizar_texto(texto)
    if not consulta:
        return None
    for a in anaqueles:
        if _normalizar_texto(a.get("_id")) == consulta:
            return str(a["_id"])
    for a in anaqueles:
        if _normalizar_texto(nombre_anaquel(a)) == consulta:
            return str(a["_id"])
    for a in anaqueles:
        codigo = _normalizar_texto(a.get("code") or a.get("codigo"))
        if codigo and codigo == consulta:
            return str(a["_id"])
    parciales = []
    for a in anaqueles:
        nombre = _normalizar_texto(nombre_anaquel(a))
        codigo = _normalizar_texto(a.get("code") or a.get("codigo"))
        campos = f"{nombre} {codigo}".strip()
        if campos and (consulta in campos or campos in consulta):
            parciales.append(a)
    if len(parciales) == 1:
        return str(parciales[0]["_id"])
    return None


def _emparejar_padre(
    candidatos: list[dict[str, Any]], texto: Optional[str], *, madre: bool
) -> Optional[str]:
    """Empareja un nombre/arete dictado con un animal compatible por sexo."""
    consulta = _normalizar_texto(texto)
    if not consulta:
        return None
    permitidos = (
        {"female", "unknown", ""} if madre else {"male", "unknown", ""}
    )
    validos = [
        a
        for a in candidatos
        if str(a.get("sex") or "unknown").strip().lower() in permitidos
    ]
    exactos = [
        a for a in validos if _normalizar_texto(a.get("tag_id")) == consulta
    ]
    if exactos:
        return str(exactos[0]["_id"])
    parciales = []
    for a in validos:
        tag = _normalizar_texto(a.get("tag_id"))
        if tag and (consulta in tag or tag in consulta):
            parciales.append(a)
    if parciales:
        return str(parciales[0]["_id"])
    por_especie = []
    for a in validos:
        campos = " ".join(
            _normalizar_texto(a.get(clave)) for clave in ("species", "breed")
        )
        if campos.strip() and consulta in campos:
            por_especie.append(a)
    # Especie/raza sólo si no hay duda entre varios animales.
    if len(por_especie) == 1:
        return str(por_especie[0]["_id"])
    return None


async def _contexto_ganado(tienda_id: str) -> tuple[str, str]:
    """Animales e insumos actuales del rancho para el prompt."""
    db = get_db()
    animales = await (
        db.livestock.find(
            _filtro_livestock(tienda_id),
            {"tag_id": 1, "species": 1, "breed": 1, "status": 1, "weight_kg": 1, "sex": 1},
        )
        .limit(80)
        .to_list(None)
    )
    insumos = await (
        db.ranch_supplies.find({"tienda_id": tienda_id}, {"name": 1, "unit": 1, "quantity": 1})
        .limit(80)
        .to_list(None)
    )
    animales_txt = ", ".join(
        f"{a.get('tag_id') or a.get('species')} ({a.get('species')} {a.get('breed', '')}, "
        f"{a.get('sex', 'unknown')}, {a.get('weight_kg', 0)} kg, {a.get('status', 'active')})"
        for a in animales
    ) or "(vacío)"
    insumos_txt = ", ".join(
        f"{i.get('name')} ({i.get('quantity', 0)} {i.get('unit', 'pza')})"
        for i in insumos
    ) or "(vacío)"
    return animales_txt, insumos_txt


@router.post("/parse-livestock", response_model=LivestockAssistantOut)
async def parse_livestock(
    payload: VoiceParseLivestock,
    tienda_id: str = Depends(get_current_tienda),
    _modo: dict = Depends(require_modo("livestock")),
) -> LivestockAssistantOut:
    """Interpreta una frase libre del rancho: alta, edición, venta o insumo."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )

    animales_txt, insumos_txt = await _contexto_ganado(tienda_id)
    sistema = (
        "Eres el asistente de un rancho. Recibes una frase del personal y "
        "devuelves SOLO un objeto JSON con esta forma exacta: "
        '{"action": "create_animal|update_animal|sell_animal|update_supply|unknown", '
        '"animal": {"tag_id": texto o null, "species": texto o null, "breed": '
        'texto o null, "weight_kg": número o null, "sex": "female|male|unknown" '
        'o null, "notes": texto o null, "sale_price": número o null, '
        '"birth_date": texto o null, "edad_anios": entero o null, '
        '"edad_meses": entero o null, "mother_name_or_tag": texto o null, '
        '"father_name_or_tag": texto o null}, "supply": {"name": texto o null, '
        '"unit": texto o null, "delta": número o null}}. '
        "Reglas: deja en null lo que NO se mencionó y no inventes datos. Usa "
        "create_animal para un animal nuevo, update_animal para cambiar peso/"
        "notas/raza, sell_animal para venderlo (con sale_price si se dijo) y "
        "update_supply para surtir (delta positivo) o usar (delta negativo) "
        "pastura/medicamentos. Si no entiendes usa action unknown. "
        f"Animales actuales: {animales_txt}. "
        f"Insumos actuales: {insumos_txt}."
    )

    try:
        datos = await _chat_json(
            payload.text,
            sistema,
            "No se pudo entender el comando del rancho. Intenta de nuevo.",
        )
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El asistente tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar el comando del rancho")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender el comando del rancho. Intenta de nuevo.",
        ) from exc

    accion = str(datos.get("action") or "unknown").strip()
    if accion not in (
        "create_animal",
        "update_animal",
        "sell_animal",
        "update_supply",
        "unknown",
    ):
        accion = "unknown"

    def _texto(valor: Any) -> Optional[str]:
        if valor is None:
            return None
        limpio = str(valor).strip()
        return limpio or None

    def _numero(valor: Any) -> Optional[float]:
        try:
            return round(float(valor), 2) if valor is not None else None
        except (TypeError, ValueError):
            return None

    animal_raw = datos.get("animal") if isinstance(datos.get("animal"), dict) else {}
    sexo = _texto(animal_raw.get("sex"))
    if sexo not in ("female", "male", "unknown"):
        sexo = None
    try:
        anios = (
            int(animal_raw["edad_anios"])
            if animal_raw.get("edad_anios") is not None
            else None
        )
    except (TypeError, ValueError):
        anios = None
    try:
        meses = (
            int(animal_raw["edad_meses"])
            if animal_raw.get("edad_meses") is not None
            else None
        )
    except (TypeError, ValueError):
        meses = None
    animal = LivestockAnimalAI(
        tag_id=_texto(animal_raw.get("tag_id")),
        species=_texto(animal_raw.get("species")),
        breed=_texto(animal_raw.get("breed")),
        weight_kg=_numero(animal_raw.get("weight_kg")),
        sex=sexo,
        notes=_texto(animal_raw.get("notes")),
        mother_name_or_tag=_texto(animal_raw.get("mother_name_or_tag")),
        father_name_or_tag=_texto(animal_raw.get("father_name_or_tag")),
        sale_price=_numero(animal_raw.get("sale_price")),
        birth_date=_texto(animal_raw.get("birth_date")),
        edad_anios=anios,
        edad_meses=meses,
    ) if any(v is not None for v in animal_raw.values()) else None

    if animal is not None and (
        animal.mother_name_or_tag or animal.father_name_or_tag
    ):
        candidatos = await _candidatos_padres(tienda_id)
        if animal.mother_name_or_tag:
            animal.mother_id = _emparejar_padre(
                candidatos, animal.mother_name_or_tag, madre=True
            )
        if animal.father_name_or_tag:
            animal.father_id = _emparejar_padre(
                candidatos, animal.father_name_or_tag, madre=False
            )

    supply_raw = datos.get("supply") if isinstance(datos.get("supply"), dict) else {}
    supply = LivestockSupplyAI(
        name=_texto(supply_raw.get("name")),
        unit=_texto(supply_raw.get("unit")),
        delta=_numero(supply_raw.get("delta")),
    ) if any(v is not None for v in supply_raw.values()) else None

    return LivestockAssistantOut(action=accion, animal=animal, supply=supply)


@router.post("/parse-hardware", response_model=HardwareAssistantOut)
async def parse_hardware(
    payload: VoiceParseHardware,
    tienda_id: str = Depends(get_current_tienda),
    _modo: dict = Depends(require_modo("hardware")),
) -> HardwareAssistantOut:
    """Interpreta lenguaje libre de ferretería (medidas, calibres, fracciones)."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )

    productos = await (
        get_db()
        .productos.find(
            {"tienda_id": tienda_id},
            {"nombre": 1, "marca": 1, "brand": 1, "size_spec": 1,
             "precio_venta": 1, "cantidad": 1},
        )
        .limit(80)
        .to_list(None)
    )
    lista = ", ".join(
        f"{p.get('nombre')} {p.get('brand') or p.get('marca') or ''} "
        f"{p.get('size_spec') or ''} (${p.get('precio_venta', 0)}, "
        f"stock {p.get('cantidad', 0)})"
        for p in productos
    ) or "(vacío)"
    anaqueles = await (
        get_db()
        .hardware_shelves.find(
            filtro_anaqueles(tienda_id),
            {
                "name": 1,
                "nombre": 1,
                "code": 1,
                "codigo": 1,
                "sort_order": 1,
                "orden": 1,
            },
        )
        .limit(60)
        .to_list(None)
    )
    anaqueles.sort(
        key=lambda a: (
            int(a.get("sort_order") or a.get("orden") or 0),
            nombre_anaquel(a).casefold(),
        )
    )
    anaqueles_txt = ", ".join(
        f"{a['_id']} = {nombre_anaquel(a)}"
        + (
            f" (código {a.get('code') or a.get('codigo')})"
            if (a.get("code") or a.get("codigo"))
            else ""
        )
        for a in anaqueles
        if nombre_anaquel(a)
    ) or "(ninguno)"

    sistema = (
        "Eres el asistente de una ferretería. Recibes una frase del personal y "
        "devuelves SOLO un objeto JSON con esta forma exacta: "
        '{"action": "add_to_sale|create_quote|create_product|restock_product", '
        '"customer_name": texto o null, "project_name": texto o null, '
        '"items": [{"name": texto, "size_spec": texto o null, "quantity": '
        'número, "unit_type": "pza|metro|kg|litro|caja|bulto" o null, '
        '"unit_price": número o null}], "new_product": {"name": texto o null, '
        '"brand": texto o null, "size_spec": texto o null, "location": texto o '
        'null, "shelf": texto o null, "shelf_id": texto o null, '
        '"unit_type": texto o null, "price": '
        'número o null, "quantity": número o null, "supplier": texto o null}}. '
        "Reglas: deja en null lo NO mencionado y no inventes datos. Interpreta "
        "fracciones y calibres (1/2\" -> 1/2 pulgada, calibre 12) en size_spec. "
        "Usa add_to_sale para una venta normal, create_quote si piden "
        "cotización/presupuesto (incluye cliente o proyecto), create_product "
        "si es un producto nuevo y restock_product si llega mercancía "
        "(quantity positiva). quantity puede ser decimal (2.5 metros). "
        "Si mencionan un anaquel o sección, elige SOLO uno de la lista y copia "
        "su id exacto en new_product.shelf_id (y su nombre en shelf); si no "
        "aparece en la lista, deja ambos null. "
        f"Productos de la tienda: {lista}. "
        f"Anaqueles de la tienda (id = nombre): {anaqueles_txt}."
    )

    try:
        datos = await _chat_json(
            payload.text,
            sistema,
            "No se pudo entender la frase de ferretería. Intenta de nuevo.",
        )
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El asistente tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar la frase de ferretería")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender la frase. Intenta de nuevo.",
        ) from exc

    accion = str(datos.get("action") or "add_to_sale").strip()
    if accion not in (
        "add_to_sale",
        "create_quote",
        "create_product",
        "restock_product",
    ):
        accion = "add_to_sale"

    def _texto(valor: Any) -> Optional[str]:
        if valor is None:
            return None
        limpio = str(valor).strip()
        return limpio or None

    def _numero(valor: Any) -> Optional[float]:
        if valor is None:
            return None
        texto_num = str(valor).strip().replace(",", ".")
        try:
            return round(float(texto_num), 3)
        except (TypeError, ValueError):
            return None

    items: list[HardwareItemAI] = []
    for bruto in (datos.get("items") or [])[:60]:
        if not isinstance(bruto, dict):
            continue
        nombre = _texto(bruto.get("name"))
        if nombre is None:
            continue
        unidad = _texto(bruto.get("unit_type"))
        if unidad not in ("pza", "metro", "kg", "litro", "caja", "bulto"):
            unidad = None
        items.append(
            HardwareItemAI(
                name=nombre,
                size_spec=_texto(bruto.get("size_spec")),
                quantity=max(_numero(bruto.get("quantity")) or 1, 0.001),
                unit_type=unidad,
                unit_price=_numero(bruto.get("unit_price")),
            )
        )

    nueva_raw = (
        datos.get("new_product")
        if isinstance(datos.get("new_product"), dict)
        else {}
    )
    nueva = HardwareNewProductAI(
        name=_texto(nueva_raw.get("name")),
        brand=_texto(nueva_raw.get("brand")),
        size_spec=_texto(nueva_raw.get("size_spec")),
        location=_texto(nueva_raw.get("location")),
        shelf=_texto(nueva_raw.get("shelf")),
        shelf_id=_texto(nueva_raw.get("shelf_id")),
        unit_type=_texto(nueva_raw.get("unit_type")),
        price=_numero(nueva_raw.get("price")),
        quantity=_numero(nueva_raw.get("quantity")),
        supplier=_texto(nueva_raw.get("supplier")),
    ) if any(v is not None for v in nueva_raw.values()) else None

    if nueva is not None:
        nueva.shelf_id = _emparejar_anaquel(
            anaqueles, nueva.shelf_id or nueva.shelf
        )

    return HardwareAssistantOut(
        action=accion,
        customer_name=_texto(datos.get("customer_name")),
        project_name=_texto(datos.get("project_name")),
        items=items,
        new_product=nueva,
    )


# ---------------------------------------------------------------------------
# Agente conversacional (burbuja de IA): lenguaje natural, acciones
# encadenadas, calculadora segura y resumen real de MongoDB.
# ---------------------------------------------------------------------------
TIPOS_AGENTE = {
    "retail": "create_product",
    "hardware": "create_product",
    "food": "create_product",
    "livestock": "create_livestock",
}

TIPOS_PERMITIDOS = {
    "create_category",
    "create_shelf",
    "create_product",
    "update_stock",
    "register_sale",
    "add_debt",
    "create_livestock",
    "query_summary",
    "calculate",
}

TIPOS_ESCRITURA = TIPOS_PERMITIDOS - {"query_summary", "calculate"}

_ALIAS_TIPOS = {
    "create_menu_item": "create_product",
    "create_animal": "create_livestock",
    "add_debtor": "add_debt",
    "create_debt": "add_debt",
    "adjust_stock": "update_stock",
    "create_sale": "register_sale",
    "sale": "register_sale",
    "create_shelves": "create_shelf",
    "add_category": "create_category",
    "new_category": "create_category",
    "create_section": "create_category",
    "create_department": "create_category",
    "create_group": "create_category",
    "create_family": "create_category",
    "create_line": "create_category",
    "calc": "calculate",
    "calculator": "calculate",
    "summary": "query_summary",
    "query": "query_summary",
}

_GIRO_AGENTE = {
    "retail": "tienda de abarrotes",
    "hardware": "ferretería",
    "food": "restaurante / comida",
    "livestock": "rancho / ganado",
}

_UNIDADES_AGENTE = {"pza", "metro", "kg", "litro", "caja", "bulto"}

_PLANTILLA_AGENTE = """Eres MaLife, el asistente conversacional de un punto de venta.
El negocio está en modo __MODO__ (__GIRO__). Responde en el idioma __LANG__
(es=español, en=inglés, ur=urdu).

Devuelve SIEMPRE un objeto JSON válido con esta forma exacta:
{"reply": "respuesta natural, breve y amigable",
 "needs_clarification": false,
 "actions": [
   {"type": "create_category | create_shelf | create_product | update_stock | register_sale | add_debt | create_livestock | query_summary | calculate",
    "summary": "descripción corta y legible para la tarjeta de confirmación",
    "expression": "solo si type == calculate, ej. 120 + 45 + 30",
    "payload": {}}
 ]}

Una categoría es una agrupación o sección de productos/registros del negocio
(ej. "Bebidas", "Herramientas", "Postres", "Plomería"). Los usuarios también
la llaman "sección", "departamento", "grupo", "familia" o "línea": son
sinónimos de categoría y NUNCA debes pedir aclaración solo por usar esas
palabras.

Tipos de acción y su payload:
- create_category (todos los giros): {"name": "..."} con el nombre de la
  categoría. Si ya existe una con el mismo nombre, el servidor la reutiliza.
- create_shelf (solo ferretería): {"name": "...", "code": null, "description": null}
- create_product: {"name": "...", "quantity": 1, "price": 0, "unit": "pza",
  "category": null, "shelf": null, "notes": null}. En modo food crea un
  platillo del menú. En ferretería usa "shelf" con el nombre o ID real del
  anaquel.
- update_stock: {"product_id": "...", "product_name": "...", "delta": 5}
  (delta positivo suma, negativo resta) o bien {"quantity": 20} para fijar
  existencias. Usa el nombre/ID real del contexto.
- register_sale: {"items": [{"product_id": "...", "name": "...",
  "quantity": 1, "price": 0}], "paid": null}
- add_debt (solo tienda/retail): {"name": "cliente", "amount": 0,
  "reason": null}
- create_livestock (solo ganado): {"name": "arete", "species": "Borrego",
  "breed": null, "sex": "unknown", "weight_kg": 0, "notes": null}
- query_summary: {"period": "hoy | semana | mes | stock | deuda"}
- calculate: "expression" con números y operadores + - * / ( ) y payload {}.

Ejemplos de categorías:
- "Crea una categoría llamada Bebidas" ->
  needs_clarification=false, una action create_category con
  payload {"name": "Bebidas"} (NO pidas aclaración).
- "Hazme la sección de Plomería y mete 5 codos de media a 12" ->
  dos actions en orden:
  1) create_category {"name": "Plomería"}
  2) create_product {"name": "Codo de media", "quantity": 5, "price": 12,
     "unit": "pza", "category": "Plomería"}
- "Crea el departamento de Postres y agrega pastel de chocolate a 80" ->
  [create_category {"name": "Postres"}, create_product {"name": "Pastel de
  chocolate", "quantity": 1, "price": 80, "category": "Postres"}].

Reglas obligatorias:
- Entiende lenguaje suelto, modismos, frases incompletas y varias peticiones
  en una sola oración.
- Devuelve una action por cada petición, EN ORDEN de ejecución. Ejemplo:
  "crea el anaquel Plomería y pon 10 codos de 1/2 a 15 pesos" ->
  [create_shelf Plomería, create_product Codos ... shelf Plomería].
- Cuando pidan crear una categoría, sección, departamento, grupo, familia o
  línea (aunque el nombre sea nuevo), propón create_category de inmediato con
  needs_clarification=false; no preguntes qué es una categoría.
- Si encadenas create_category con create_product, usa en "category"
  exactamente el mismo nombre de la categoría creada.
- Usa SOLO nombres e IDs que existan en el CONTEXTO; no inventes IDs ni
  nombres de productos, anaqueles o clientes. Para asignar un producto a una
  categoría que ya existe, usa el nombre exacto de la lista de CATEGORÍAS
  EXISTENTES. Si no estás seguro de una referencia, pregunta con
  needs_clarification=true y actions=[].
- Para preguntas de seguimiento usa el HISTORIAL (ej. "ahora súmale 25" se
  refiere al producto o cálculo anterior). "¿A qué precio lo vendes?" usa el
  precio real del contexto.
- Para cálculos matemáticos usa type="calculate" con "expression" y NO
  inventes el resultado; el servidor lo calcula.
- Para preguntas de ventas, stock, deudas o resumen usa type="query_summary";
  nunca inventes cifras.
- No inventes precios, cantidades ni nombres faltantes. Si falta un dato
  esencial, pregunta antes de proponer la acción.
- Si la frase no requiere ninguna acción, devuelve "actions": [] y una
  respuesta útil y natural.
- Máximo 12 actions. El summary de cada action debe describir claramente lo
  que se hará, en el idioma __LANG__.

CONTEXTO REAL DE LA TIENDA (ligero, para empatar referencias):
__CONTEXTO__
"""


def _sistema_agente(modo: str, lang: str, contexto: str = "") -> str:
    return (
        _PLANTILLA_AGENTE.replace("__MODO__", modo)
        .replace("__GIRO__", _GIRO_AGENTE.get(modo, modo))
        .replace("__LANG__", lang)
        .replace("__CONTEXTO__", contexto or "(sin registros en este giro)")
    )


def _texto_agente(valor: Any) -> Optional[str]:
    if valor is None:
        return None
    if isinstance(valor, (dict, list)):
        return None
    limpio = " ".join(str(valor).split())
    return limpio or None


def _numero_opcional(valor: Any) -> Optional[float]:
    """Número del dictado o None si falta / no se entiende."""
    if valor is None or isinstance(valor, bool):
        return None
    if isinstance(valor, (int, float)):
        try:
            numero = float(valor)
        except (TypeError, ValueError, OverflowError):
            return None
    else:
        texto = str(valor).strip()
        if not texto:
            return None
        if "," in texto and "." in texto:
            texto = texto.replace(",", "")
        else:
            texto = texto.replace(",", ".")
        texto = re.sub(r"[^0-9eE+\-.]", "", texto)
        try:
            numero = float(texto)
        except (TypeError, ValueError):
            return None
    if not math.isfinite(numero):
        return None
    return round(numero, 3)


def _numero_agente(valor: Any, defecto: float = 0) -> float:
    numero = _numero_opcional(valor)
    return defecto if numero is None else numero


def _primer_valor(payload: dict[str, Any], claves: tuple[str, ...]) -> Any:
    for clave in claves:
        if clave in payload and payload[clave] is not None:
            valor = payload[clave]
            if isinstance(valor, str) and not valor.strip():
                continue
            return valor
    return None


def _primer_texto(payload: dict[str, Any], claves: tuple[str, ...]) -> Optional[str]:
    return _texto_agente(_primer_valor(payload, claves))


def _normalizar_nombre(valor: Any) -> str:
    texto = unicodedata.normalize("NFKD", str(valor or ""))
    texto = "".join(c for c in texto if not unicodedata.combining(c))
    return " ".join(texto.casefold().split())


def _etiqueta(lang: str, es: str, en: str, ur: str) -> str:
    if lang == "en":
        return en
    if lang == "ur":
        return ur
    return es


def _formatear_numero(valor: float) -> str:
    if abs(valor - round(valor)) < 1e-9:
        return str(int(round(valor)))
    return f"{valor:.4f}".rstrip("0").rstrip(".")


# ------------------------------ Calculadora --------------------------------
def _evaluar_expresion(expresion: Any) -> float | int:
    """Evalúa una expresión aritmética sin ``eval`` (AST restringido)."""
    texto = str(expresion or "").strip()
    if not texto:
        raise ValueError("Falta la expresión matemática.")
    if len(texto) > 300:
        raise ValueError("La expresión es demasiado larga.")
    texto = (
        texto.replace("×", "*")
        .replace("÷", "/")
        .replace("−", "-")
        .replace("–", "-")
        .replace("^", "**")
    )
    texto = re.sub(r"(?<=\d)\s*[xX]\s*(?=\d)", "*", texto)
    texto = re.sub(r"(?<=\d),(?=\d)", ".", texto)
    texto = texto.replace(" ", "")
    if not texto or not re.fullmatch(r"[0-9+\-*/().%]+", texto):
        raise ValueError("La expresión contiene caracteres no permitidos.")

    try:
        arbol = ast.parse(texto, mode="eval")
    except SyntaxError as exc:
        raise ValueError("La expresión no es válida.") from exc

    def _eval(nodo: ast.AST) -> float:
        if isinstance(nodo, ast.Expression):
            return _eval(nodo.body)
        if isinstance(nodo, ast.Constant):
            if isinstance(nodo.value, bool) or not isinstance(
                nodo.value, (int, float)
            ):
                raise ValueError("Solo se permiten números.")
            return float(nodo.value)
        if isinstance(nodo, ast.UnaryOp):
            valor = _eval(nodo.operand)
            if isinstance(nodo.op, ast.UAdd):
                return +valor
            if isinstance(nodo.op, ast.USub):
                return -valor
            raise ValueError("Operador no permitido.")
        if isinstance(nodo, ast.BinOp):
            izq = _eval(nodo.left)
            der = _eval(nodo.right)
            if isinstance(nodo.op, ast.Add):
                resultado = izq + der
            elif isinstance(nodo.op, ast.Sub):
                resultado = izq - der
            elif isinstance(nodo.op, ast.Mult):
                resultado = izq * der
            elif isinstance(nodo.op, ast.Div):
                if der == 0:
                    raise ValueError("No se puede dividir entre cero.")
                resultado = izq / der
            elif isinstance(nodo.op, ast.FloorDiv):
                if der == 0:
                    raise ValueError("No se puede dividir entre cero.")
                resultado = izq // der
            elif isinstance(nodo.op, ast.Mod):
                if der == 0:
                    raise ValueError("No se puede dividir entre cero.")
                resultado = izq % der
            elif isinstance(nodo.op, ast.Pow):
                if abs(der) > 12:
                    raise ValueError("El exponente es demasiado grande.")
                resultado = izq**der
            else:
                raise ValueError("Operador no permitido.")
            if not math.isfinite(resultado) or abs(resultado) > 1e15:
                raise ValueError("El resultado es demasiado grande.")
            return float(resultado)
        raise ValueError("La expresión no es válida.")

    try:
        resultado = _eval(arbol)
    except (OverflowError, ZeroDivisionError) as exc:
        raise ValueError("No se pudo calcular la expresión.") from exc
    if not math.isfinite(resultado):
        raise ValueError("El resultado no es válido.")
    return int(round(resultado)) if abs(resultado - round(resultado)) < 1e-9 else round(resultado, 6)


# --------------------------- Contexto de MongoDB ---------------------------
async def _docs_agente(
    coleccion: Any,
    filtro: dict[str, Any],
    proyeccion: Optional[dict[str, Any]] = None,
    limite: int = 200,
) -> list[dict[str, Any]]:
    """Lectura tolerante para colecciones reales y dobles de prueba."""
    try:
        cursor = (
            coleccion.find(filtro, proyeccion)
            if proyeccion is not None
            else coleccion.find(filtro)
        )
    except TypeError:
        cursor = coleccion.find(filtro)
    if hasattr(cursor, "limit"):
        try:
            cursor = cursor.limit(limite)
        except Exception:  # noqa: BLE001
            pass
    documentos = await cursor.to_list(None)
    return [doc for doc in (documentos or []) if isinstance(doc, dict)]


def _filtro_inventario(tienda_id: str, modo: str) -> dict[str, Any]:
    if modo == "retail":
        modo_filtro = {
            "$or": [
                {"modulo": "retail"},
                {"modulo": {"$exists": False}},
                {"modulo": None},
                {"business_mode": "retail"},
                {"business_mode": {"$exists": False}},
            ]
        }
    else:
        modo_filtro = {
            "$or": [{"modulo": modo}, {"business_mode": modo}]
        }
    return {"$and": [{"tienda_id": tienda_id}, modo_filtro]}


def _nombre_doc(doc: dict[str, Any], modo: str = "") -> str:
    if modo == "livestock":
        return str(doc.get("tag_id") or doc.get("name") or doc.get("nombre") or "").strip()
    return str(doc.get("nombre") or doc.get("name") or "").strip()


async def _cargar_contexto_agente(
    tienda_id: Any, modo: str
) -> tuple[str, dict[str, Any]]:
    """Contexto ligero (nombres e IDs reales) para que Groq no adivine."""
    if not isinstance(tienda_id, str) or not ObjectId.is_valid(tienda_id):
        return "(sin contexto disponible)", {}
    db = get_db()
    lineas: list[str] = []
    meta: dict[str, Any] = {}
    try:
        # Categorías propias de la tienda autenticada.
        try:
            categorias = await _docs_agente(
                db.categories,
                filtro_categorias(tienda_id),
                {"nombre": 1},
                limite=200,
            )
            nombres = sorted(
                {
                    str(d.get("nombre") or "").strip()
                    for d in categorias
                    if str(d.get("nombre") or "").strip()
                },
                key=str.casefold,
            )
            meta["categorias"] = len(nombres)
            lineas.append(
                "CATEGORÍAS EXISTENTES DE ESTA TIENDA (usa el nombre exacto):"
            )
            lineas.append(", ".join(nombres) if nombres else "(ninguna)")
        except Exception:  # noqa: BLE001
            logger.debug(
                "Sin categorías para el contexto del agente", exc_info=True
            )
        if modo == "food":
            docs = await _docs_agente(
                db.menu_items, {"tienda_id": tienda_id}, limite=40
            )
            meta["menu_items"] = len(docs)
            lineas.append("Platillos del menú (id | nombre | precio | categoría):")
            for doc in docs[:40]:
                lineas.append(
                    f"- {doc.get('_id')} | {_nombre_doc(doc, modo)} | "
                    f"{doc.get('price', 0)} | {doc.get('category') or ''}"
                )
        elif modo == "livestock":
            docs = await _docs_agente(
                db.livestock, {"tienda_id": tienda_id}, limite=50
            )
            activos = [
                d for d in docs if str(d.get("status") or "active") == "active"
            ]
            meta["animales"] = len(activos)
            lineas.append("Animales (id | arete | especie | sexo | peso | estado):")
            for doc in docs[:50]:
                lineas.append(
                    f"- {doc.get('_id')} | {_nombre_doc(doc, modo)} | "
                    f"{doc.get('species') or ''} | {doc.get('sex') or ''} | "
                    f"{doc.get('weight_kg', 0)} kg | {doc.get('status') or 'active'}"
                )
        else:
            docs = await _docs_agente(
                db.productos, _filtro_inventario(tienda_id, modo), limite=50
            )
            meta["productos"] = len(docs)
            lineas.append(
                "Productos (id | nombre | precio | stock | unidad | categoría | anaquel):"
            )
            for doc in docs[:50]:
                lineas.append(
                    f"- {doc.get('_id')} | {_nombre_doc(doc)} | "
                    f"{doc.get('precio_venta', 0)} | {doc.get('cantidad', 0)} | "
                    f"{doc.get('unit_type') or 'pza'} | {doc.get('categoria') or ''} | "
                    f"{doc.get('shelf_id') or ''}"
                )
            if modo == "hardware":
                try:
                    estantes = await _docs_agente(
                        db.hardware_shelves,
                        filtro_anaqueles(tienda_id),
                        limite=40,
                    )
                    meta["anaqueles"] = len(estantes)
                    lineas.append("Anaqueles (id | nombre):")
                    for doc in estantes[:40]:
                        lineas.append(
                            f"- {doc.get('_id')} | {nombre_anaquel(doc)}"
                        )
                except Exception:  # noqa: BLE001
                    logger.debug("Sin anaqueles para contexto", exc_info=True)
            if modo == "retail":
                try:
                    deudores = await _docs_agente(
                        db.debtors, {"tienda_id": tienda_id}, limite=30
                    )
                    lineas.append("Clientes con fiado (nombre | deuda):")
                    for doc in deudores[:30]:
                        lineas.append(
                            f"- {doc.get('name') or ''} | {doc.get('total_debt', 0)}"
                        )
                except Exception:  # noqa: BLE001
                    logger.debug("Sin deudores para contexto", exc_info=True)
    except Exception:  # noqa: BLE001
        logger.exception("No se pudo cargar el contexto del agente")
    return "\n".join(lineas)[:6000], meta


def _historial_limpio(valor: Any) -> list[dict[str, str]]:
    if not isinstance(valor, (list, tuple)):
        return []
    salida: list[dict[str, str]] = []
    for turno in list(valor)[-14:]:
        if isinstance(turno, dict):
            rol = str(
                turno.get("role") or turno.get("rol") or "user"
            ).strip().lower()
            if rol in ("assistant", "asistente", "bot", "ia"):
                rol = "assistant"
            elif rol in ("user", "usuario", "human"):
                rol = "user"
            else:
                continue
            contenido = _texto_agente(
                turno.get("content")
                or turno.get("text")
                or turno.get("message")
                or turno.get("mensaje")
            )
            if contenido:
                salida.append({"role": rol, "content": contenido[:1200]})
        elif isinstance(turno, str) and turno.strip():
            salida.append({"role": "user", "content": turno.strip()[:1200]})
    return salida[-10:]


# ------------------------- Normalización de acciones ------------------------
def _normalizar_payload_accion(
    tipo: str, payload_bruto: Any, modo: str
) -> dict[str, Any]:
    p = dict(payload_bruto) if isinstance(payload_bruto, dict) else {}

    if tipo == "create_category":
        return {
            "name": _primer_texto(
                p,
                (
                    "name",
                    "nombre",
                    "category",
                    "categoria",
                    "category_name",
                    "nombre_categoria",
                    "section",
                    "seccion",
                    "department",
                    "departamento",
                    "group",
                    "grupo",
                    "family",
                    "familia",
                    "line",
                    "linea",
                ),
            )
            or ""
        }

    if tipo == "create_product":
        nombre = _primer_texto(
            p, ("name", "nombre", "product_name", "producto", "item")
        )
        cantidad = _numero_opcional(
            _primer_valor(
                p, ("quantity", "cantidad", "qty", "stock", "existencias")
            )
        )
        precio = _numero_opcional(
            _primer_valor(
                p,
                (
                    "price",
                    "precio",
                    "precio_venta",
                    "unit_price",
                    "sale_price",
                ),
            )
        )
        unidad = (
            _primer_texto(p, ("unit", "unidad", "unit_type")) or "pza"
        ).lower()
        if unidad not in _UNIDADES_AGENTE:
            unidad = "pza"
        q = {
            "name": nombre or "",
            "quantity": 1 if cantidad is None else max(0, cantidad),
            "price": precio,
            "unit": unidad,
            "category": _primer_texto(p, ("category", "categoria")),
            "notes": _primer_texto(
                p, ("notes", "notas", "specifications", "especificaciones")
            ),
            "shelf": _primer_texto(
                p, ("shelf", "shelf_name", "anaquel", "shelf_id")
            ),
        }
        for clave in ("species", "breed", "sex", "weight_kg"):
            if clave in p:
                q[clave] = p[clave]
        for clave in ("brand", "size_spec", "supplier", "sku", "location"):
            if clave in p:
                q[clave] = p[clave]
        return q

    if tipo == "create_livestock":
        return {
            "name": _primer_texto(
                p, ("name", "tag_id", "arete", "nombre", "animal")
            )
            or "",
            "species": _primer_texto(p, ("species", "especie")),
            "breed": _primer_texto(p, ("breed", "raza")),
            "sex": _primer_texto(p, ("sex", "sexo")),
            "weight_kg": _numero_opcional(
                _primer_valor(p, ("weight_kg", "peso", "weight", "kg"))
            ),
            "notes": _primer_texto(p, ("notes", "notas")),
        }

    if tipo == "create_shelf":
        return {
            "name": _primer_texto(
                p, ("name", "nombre", "shelf", "shelf_name", "anaquel", "seccion")
            )
            or "",
            "code": _primer_texto(p, ("code", "codigo", "etiqueta")),
            "description": _primer_texto(
                p, ("description", "descripcion")
            ),
            "orden": _numero_opcional(
                _primer_valor(p, ("orden", "sort_order"))
            ),
        }

    if tipo == "update_stock":
        producto_id = _primer_texto(
            p, ("product_id", "productId", "id")
        )
        producto_nombre = _primer_texto(
            p, ("product_name", "name", "producto", "nombre", "item")
        )
        delta = _numero_opcional(
            _primer_valor(
                p, ("delta", "change", "cambio", "adjustment", "ajuste")
            )
        )
        cantidad = _numero_opcional(
            _primer_valor(
                p,
                (
                    "quantity",
                    "cantidad",
                    "stock",
                    "new_quantity",
                    "nuevo_stock",
                    "nueva_cantidad",
                ),
            )
        )
        q: dict[str, Any] = {
            "name": producto_nombre or "",
            "product_name": producto_nombre,
            "quantity": cantidad,
        }
        if producto_id:
            q["product_id"] = producto_id
        if delta is not None:
            q["delta"] = delta
        return q

    if tipo == "register_sale":
        crudos = p.get("items")
        if isinstance(crudos, dict):
            crudos = [crudos]
        if not isinstance(crudos, list) or not crudos:
            if any(
                k in p
                for k in (
                    "name",
                    "product_name",
                    "product_id",
                    "producto",
                    "nombre",
                )
            ):
                crudos = [p]
            else:
                crudos = []
        items: list[dict[str, Any]] = []
        for bruto in crudos[:50]:
            if not isinstance(bruto, dict):
                continue
            nombre = _primer_texto(
                bruto, ("name", "product_name", "nombre", "producto", "item")
            )
            pid = _primer_texto(bruto, ("product_id", "productId", "id"))
            cantidad = _numero_opcional(
                _primer_valor(bruto, ("quantity", "cantidad", "qty"))
            )
            precio = _numero_opcional(
                _primer_valor(
                    bruto,
                    (
                        "price",
                        "precio",
                        "precio_unitario",
                        "unit_price",
                        "new_price",
                    ),
                )
            )
            items.append(
                {
                    "product_id": pid,
                    "name": nombre or "",
                    "quantity": 1 if cantidad is None else max(1, cantidad),
                    "price": precio,
                }
            )
        return {
            "items": items,
            "paid": _numero_opcional(
                _primer_valor(
                    p,
                    (
                        "paid",
                        "monto_recibido",
                        "amount_received",
                        "recibido",
                        "cash",
                        "efectivo",
                    ),
                )
            ),
        }

    if tipo == "add_debt":
        return {
            "name": _primer_texto(
                p,
                (
                    "name",
                    "person",
                    "customer_name",
                    "persona",
                    "debtor",
                    "cliente",
                    "nombre",
                ),
            )
            or "",
            "amount": _numero_opcional(
                _primer_valor(
                    p,
                    (
                        "amount",
                        "monto",
                        "total",
                        "total_debt",
                        "debt",
                        "deuda",
                        "price",
                    ),
                )
            ),
            "reason": _primer_texto(p, ("reason", "motivo", "notes", "notas")),
            "phone": _primer_texto(p, ("phone", "telefono")),
        }

    if tipo == "query_summary":
        periodo = _primer_texto(
            p, ("period", "periodo", "range", "rango", "query", "consulta")
        )
        return {"period": (periodo or "hoy").lower()}

    if tipo == "calculate":
        expression = _primer_texto(
            p, ("expression", "expresion", "text", "query", "operacion")
        )
        return {"expression": expression}

    return p


def _faltantes_accion(tipo: str, p: dict[str, Any], bruto: dict[str, Any]) -> list[str]:
    faltantes: list[str] = []
    if tipo == "create_category":
        if not _primer_texto(p, ("name",)):
            faltantes.append("name")
    elif tipo == "create_product":
        if not _primer_texto(p, ("name",)):
            faltantes.append("name")
        if p.get("price") is None:
            faltantes.append("price")
    elif tipo == "create_livestock":
        if not _primer_texto(p, ("name", "tag_id")):
            faltantes.append("name")
    elif tipo == "create_shelf":
        if not _primer_texto(p, ("name",)):
            faltantes.append("name")
    elif tipo == "update_stock":
        if not (
            _primer_texto(p, ("product_id",))
            or _primer_texto(p, ("product_name", "name"))
        ):
            faltantes.append("product")
        if p.get("delta") is None and p.get("quantity") is None:
            faltantes.append("delta")
    elif tipo == "register_sale":
        items = p.get("items") if isinstance(p.get("items"), list) else []
        if not items:
            faltantes.append("items")
    elif tipo == "add_debt":
        if not _primer_texto(p, ("name",)):
            faltantes.append("name")
        if _numero_opcional(p.get("amount")) is None or _numero_agente(p.get("amount"), 0) <= 0:
            faltantes.append("amount")
    elif tipo == "calculate":
        if not _primer_texto(p, ("expression",)):
            faltantes.append("expression")
    for campo in bruto.get("missing_fields") or []:
        limpio = _texto_agente(campo)
        if limpio and limpio not in faltantes:
            faltantes.append(limpio)
    return faltantes[:12]


def _resumen_accion(tipo: str, p: dict[str, Any], lang: str) -> str:
    if tipo == "create_category":
        return f"{_etiqueta(lang, 'Crear categoría', 'Create category', 'زمرہ بنائیں')}: {p.get('name') or ''}".strip()
    if tipo == "create_product":
        nombre = p.get("name") or _etiqueta(lang, "producto", "product", "پروڈکٹ")
        precio = p.get("price")
        detalle = _etiqueta(lang, "Crear producto", "Create product", "پروڈکٹ بنائیں")
        extra = ""
        if precio is not None:
            extra = f" · {_formatear_numero(float(precio))}"
        if p.get("quantity"):
            extra = f" ×{_formatear_numero(float(p.get('quantity') or 1))}" + extra
        return f"{detalle}: {nombre}{extra}"
    if tipo == "create_livestock":
        return f"{_etiqueta(lang, 'Registrar animal', 'Add livestock', 'جانور شامل کریں')}: {p.get('name') or ''}".strip()
    if tipo == "create_shelf":
        return f"{_etiqueta(lang, 'Crear anaquel', 'Create shelf', 'شیلف بنائیں')}: {p.get('name') or ''}".strip()
    if tipo == "update_stock":
        nombre = p.get("product_name") or p.get("name") or p.get("product_id") or ""
        if p.get("delta") is not None:
            return f"{_etiqueta(lang, 'Ajustar stock', 'Adjust stock', 'اسٹاک بدلیں')}: {nombre} ({p.get('delta'):+g})".replace(":+", ": +")
        return f"{_etiqueta(lang, 'Fijar stock', 'Set stock', 'اسٹاک مقرر کریں')}: {nombre} → {_formatear_numero(float(p.get('quantity') or 0))}"
    if tipo == "register_sale":
        items = p.get("items") or []
        nombres = ", ".join(
            str(i.get("name") or i.get("product_id") or "") for i in items[:4]
        )
        return f"{_etiqueta(lang, 'Registrar venta', 'Register sale', 'فروخت درج کریں')}: {nombres}"
    if tipo == "add_debt":
        return f"{_etiqueta(lang, 'Anotar fiado', 'Add debt', 'ادھار درج کریں')}: {p.get('name') or ''} · {_formatear_numero(_numero_agente(p.get('amount'), 0))}"
    if tipo == "query_summary":
        return _etiqueta(lang, "Consultar resumen", "Query summary", "خلاصہ دیکھیں")
    if tipo == "calculate":
        return str(p.get("expression") or _etiqueta(lang, "Calcular", "Calculate", "حساب کریں"))
    return tipo


# ----------------------- Resolución de datos reales -------------------------
async def _resolver_anaquel_agente(
    valor: str, tienda_id: str, nuevos: dict[str, str]
) -> Optional[str]:
    limpio = str(valor or "").strip()
    if not limpio:
        return None
    if limpio in nuevos:
        return nuevos[limpio]
    clave = _normalizar_nombre(limpio)
    if clave in nuevos:
        return nuevos[clave]
    if ObjectId.is_valid(limpio):
        return limpio
    try:
        docs = await _docs_agente(
            get_db().hardware_shelves,
            filtro_anaqueles(tienda_id),
            limite=500,
        )
    except Exception:  # noqa: BLE001
        docs = []
    for doc in docs:
        if _normalizar_nombre(nombre_anaquel(doc)) == clave:
            return str(doc.get("_id") or "")
    return None


async def _buscar_en_inventario(
    tienda_id: str, modo: str, ref_id: Optional[str], ref_nombre: Optional[str]
) -> Optional[dict[str, Any]]:
    db = get_db()
    if modo == "food":
        coleccion = db.menu_items
        filtro = {"tienda_id": tienda_id}
    else:
        coleccion = db.productos
        filtro = _filtro_inventario(tienda_id, modo)
    try:
        docs = await _docs_agente(coleccion, filtro, limite=500)
    except Exception:  # noqa: BLE001
        return None
    if ref_id:
        for doc in docs:
            if str(doc.get("_id") or "") == str(ref_id):
                return doc
    if ref_nombre:
        clave = _normalizar_nombre(ref_nombre)
        if clave:
            for doc in docs:
                if _normalizar_nombre(_nombre_doc(doc, modo)) == clave:
                    return doc
            candidatos = [
                doc
                for doc in docs
                if clave in _normalizar_nombre(_nombre_doc(doc, modo))
                or _normalizar_nombre(_nombre_doc(doc, modo)) in clave
            ]
            if candidatos:
                candidatos.sort(key=lambda d: len(_nombre_doc(d, modo)))
                return candidatos[0]
    return None


async def _resolver_animal_agente(
    tienda_id: str, ref_id: Optional[str], ref_nombre: Optional[str]
) -> Optional[dict[str, Any]]:
    try:
        docs = await _docs_agente(
            get_db().livestock, {"tienda_id": tienda_id}, limite=500
        )
    except Exception:  # noqa: BLE001
        return None
    if ref_id:
        for doc in docs:
            if str(doc.get("_id") or "") == str(ref_id):
                return doc
    if ref_nombre:
        clave = _normalizar_nombre(ref_nombre)
        for doc in docs:
            if _normalizar_nombre(_nombre_doc(doc, "livestock")) == clave:
                return doc
        for doc in docs:
            if clave and clave in _normalizar_nombre(_nombre_doc(doc, "livestock")):
                return doc
    return None


# ------------------------- Ejecución en MongoDB -----------------------------
def _entero_agente(valor: Any, defecto: int = 0) -> int:
    numero = _numero_opcional(valor)
    return defecto if numero is None else int(round(numero))


async def _buscar_categoria_agente(
    tienda_id: str, nombre: str
) -> Optional[dict[str, Any]]:
    """Busca una categoría propia de la tienda sin distinguir mayúsculas."""
    clave = " ".join(str(nombre or "").split()).casefold()
    if not clave:
        return None
    try:
        docs = await _docs_agente(
            get_db().categories,
            filtro_categorias(tienda_id),
            limite=500,
        )
    except Exception:  # noqa: BLE001
        return None
    for doc in docs:
        if str(doc.get("nombre") or "").strip().casefold() == clave:
            return doc
    return None


async def _asegurar_anaquel_categoria_agente(
    nombre: str,
    tienda_id: str,
    ahora: datetime,
    nuevos: dict[str, str],
) -> Optional[str]:
    """En ferretería, crea o encuentra el anaquel espejo de la categoría."""
    db = get_db()
    clave = clave_nombre(nombre)
    if not clave:
        return None
    try:
        existentes = await _docs_agente(
            db.hardware_shelves,
            filtro_anaqueles(tienda_id),
            limite=500,
        )
    except Exception:  # noqa: BLE001
        existentes = []

    async def _buscar() -> Optional[str]:
        try:
            docs = await _docs_agente(
                db.hardware_shelves,
                filtro_anaqueles(tienda_id),
                limite=500,
            )
        except Exception:  # noqa: BLE001
            return None
        for doc in docs:
            if clave_nombre(nombre_anaquel(doc)) == clave:
                return str(doc.get("_id") or "")
        return None

    shelf_id: Optional[str] = None
    for doc in existentes:
        if clave_nombre(nombre_anaquel(doc)) == clave:
            shelf_id = str(doc.get("_id") or "")
            break
    if shelf_id is None:
        orden = (
            max(
                (
                    _entero_agente(d.get("sort_order", d.get("orden")), 0)
                    for d in existentes
                ),
                default=-1,
            )
            + 1
        )
        documento = {
            "tienda_id": tienda_id,
            "store_id": tienda_id,
            "business_mode": "hardware",
            "name": nombre,
            "nombre": nombre,
            "nombre_key": clave,
            "code": None,
            "codigo": None,
            "description": None,
            "descripcion": None,
            "sort_order": orden,
            "created_at": ahora,
            "creado_en": ahora,
            "updated_at": ahora,
            "actualizado_en": ahora,
        }
        try:
            resultado = await db.hardware_shelves.insert_one(documento)
            shelf_id = str(getattr(resultado, "inserted_id", "") or "")
        except DuplicateKeyError:
            shelf_id = await _buscar()
    if shelf_id:
        nuevos[clave] = shelf_id
        nuevos[_normalizar_nombre(nombre)] = shelf_id
    return shelf_id


async def _crear_categoria_agente(
    p: dict[str, Any],
    tienda_id: str,
    modo: str,
    ahora: datetime,
    nuevos_anaqueles: dict[str, str],
) -> dict[str, Any]:
    """Crea una categoría de la tienda (o reutiliza una existente)."""
    db = get_db()
    nombre = " ".join(
        str(
            _primer_texto(
                p,
                (
                    "name",
                    "nombre",
                    "category",
                    "categoria",
                    "category_name",
                    "nombre_categoria",
                    "section",
                    "seccion",
                    "department",
                    "departamento",
                    "group",
                    "grupo",
                    "family",
                    "familia",
                    "line",
                    "linea",
                ),
            )
            or ""
        ).split()
    )
    if not nombre:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Escribe el nombre de la categoría.",
        )
    if len(nombre) > 80:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                "El nombre de la categoría es demasiado largo "
                "(máximo 80 caracteres)."
            ),
        )

    existente = await _buscar_categoria_agente(tienda_id, nombre)
    reused = existente is not None
    if existente is None:
        documento = {
            "nombre": nombre,
            "nombre_lower": nombre.lower(),
            "base": False,
            "tienda_id": tienda_id,
            "store_id": tienda_id,
            "business_mode": modo,
            "creado_en": ahora,
            "created_at": ahora,
        }
        try:
            resultado = await db.categories.insert_one(documento)
            doc_id = str(getattr(resultado, "inserted_id", "") or "")
        except DuplicateKeyError:
            existente = await _buscar_categoria_agente(tienda_id, nombre)
            if existente is None:
                raise
            reused = True
            doc_id = str(existente.get("_id") or "")
    else:
        doc_id = str(existente.get("_id") or "")

    nombre_final = (
        str(existente.get("nombre") or nombre) if reused else nombre
    )
    shelf_id: Optional[str] = None
    if modo == "hardware":
        shelf_id = await _asegurar_anaquel_categoria_agente(
            nombre_final, tienda_id, ahora, nuevos_anaqueles
        )

    if reused:
        datos: dict[str, Any] = {
            "id": doc_id,
            "name": nombre_final,
            "reused": True,
            "message": (
                f'La categoría "{nombre_final}" ya existe; la reutilicé.'
            ),
        }
    else:
        datos = {
            "id": doc_id,
            "name": nombre_final,
            "reused": False,
            "message": f'Categoría "{nombre_final}" creada.',
        }
    if shelf_id:
        datos["shelf_id"] = shelf_id
    return datos


async def _crear_anaquel_agente(
    p: dict[str, Any],
    tienda_id: str,
    modo: str,
    ahora: datetime,
    nuevos: dict[str, str],
) -> dict[str, Any]:
    db = get_db()
    nombre = " ".join(str(p.get("name") or "").split())
    clave = clave_nombre(nombre)
    try:
        existentes = await _docs_agente(
            db.hardware_shelves, filtro_anaqueles(tienda_id), limite=500
        )
    except Exception:  # noqa: BLE001
        existentes = []
    if any(clave_nombre(nombre_anaquel(d)) == clave for d in existentes):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un anaquel con ese nombre.",
        )
    orden_pedido = _numero_opcional(
        _primer_valor(p, ("orden", "sort_order"))
    )
    orden = (
        int(orden_pedido)
        if orden_pedido is not None
        else max(
            (
                _entero_agente(d.get("sort_order", d.get("orden")), 0)
                for d in existentes
            ),
            default=-1,
        )
        + 1
    )
    documento = {
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "business_mode": "hardware",
        "name": nombre,
        "nombre": nombre,
        "nombre_key": clave,
        "code": p.get("code"),
        "codigo": p.get("code"),
        "description": p.get("description"),
        "descripcion": p.get("description"),
        "sort_order": orden,
        "created_at": ahora,
        "creado_en": ahora,
        "updated_at": ahora,
        "actualizado_en": ahora,
    }
    resultado = await db.hardware_shelves.insert_one(documento)
    doc_id = str(getattr(resultado, "inserted_id", "") or "")
    nuevos[clave] = doc_id
    nuevos[_normalizar_nombre(nombre)] = doc_id
    return {"id": doc_id, "name": nombre, "message": f"Anaquel \"{nombre}\" creado."}


async def _preparar_producto_agente(
    p: dict[str, Any],
    tienda_id: str,
    modo: str,
    ahora: datetime,
    nuevos_anaqueles: dict[str, str],
) -> tuple[dict[str, Any], str, str, int, float]:
    """Construye el documento de producto sin insertarlo (para lote)."""
    nombre = " ".join(str(p.get("name") or "").split())
    precio = max(0.0, round(_numero_agente(p.get("price"), 0), 2))
    cantidad = max(0, int(round(_numero_agente(p.get("quantity"), 1))))
    notas = p.get("notes")
    categoria = p.get("category") or (
        "Ferretería" if modo == "hardware" else CATEGORIA_GENERAL
    )

    if modo == "food":
        documento = {
            "tienda_id": tienda_id,
            "store_id": tienda_id,
            "business_mode": "food",
            "name": nombre,
            "category": categoria if isinstance(categoria, str) else "General",
            "price": precio,
            "cost": 0.0,
            "available": True,
            "modifier_groups": [],
            "notes": str(notas) if notas is not None else None,
            "created_at": ahora,
            "updated_at": ahora,
        }
        return documento, "menu_items", nombre, cantidad, precio

    shelf_id: Optional[str] = None
    shelf_ref = _texto_agente(
        p.get("shelf")
        or p.get("shelf_name")
        or p.get("shelf_id")
        or p.get("anaquel")
    )
    if shelf_ref:
        shelf_id = await _resolver_anaquel_agente(
            shelf_ref, tienda_id, nuevos_anaqueles
        )
        if not shelf_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"No encontré el anaquel '{shelf_ref}'.",
            )

    unidad = str(p.get("unit") or "pza").strip().lower()
    if unidad not in _UNIDADES_AGENTE:
        unidad = "pza"
    categoria_texto = (
        categoria.strip() if isinstance(categoria, str) and categoria.strip()
        else ("Ferretería" if modo == "hardware" else CATEGORIA_GENERAL)
    )
    if (
        shelf_id is None
        and modo == "hardware"
        and categoria_texto != "Ferretería"
    ):
        shelf_id = await _resolver_anaquel_agente(
            categoria_texto, tienda_id, nuevos_anaqueles
        )
    notas_texto = str(notas) if notas is not None else None
    documento = {
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "business_mode": modo,
        "modulo": modo,
        "nombre": nombre,
        "barcode": normalizar_barcode(p.get("barcode") or p.get("codigo_barras")),
        "cantidad": cantidad,
        "precio_venta": precio,
        "categoria": categoria_texto,
        "especificaciones": notas_texto,
        "needs_completion": precio <= 0,
        "is_free_item": False,
        "client_tx_id": None,
        "sku": p.get("sku"),
        "brand": p.get("brand"),
        "size_spec": p.get("size_spec"),
        "location": p.get("location"),
        "shelf_id": shelf_id,
        "unit_type": unidad,
        "bulk_pack_size": _numero_opcional(p.get("bulk_pack_size")),
        "supplier": p.get("supplier"),
        "min_stock": _numero_opcional(p.get("min_stock")),
        "busqueda": f"{nombre} {categoria_texto} {notas_texto or ''}".casefold(),
        "actualizado_en": ahora,
    }
    return documento, "productos", nombre, cantidad, precio


async def _crear_producto_agente(
    p: dict[str, Any],
    tienda_id: str,
    modo: str,
    ahora: datetime,
    nuevos_anaqueles: dict[str, str],
) -> dict[str, Any]:
    """Compatibilidad: crea un solo producto (inserción individual)."""
    db = get_db()
    documento, coleccion, nombre, cantidad, precio = await _preparar_producto_agente(
        p, tienda_id, modo, ahora, nuevos_anaqueles
    )
    if coleccion == "menu_items":
        resultado = await db.menu_items.insert_one(documento)
        return {
            "id": str(getattr(resultado, "inserted_id", "") or ""),
            "name": nombre,
            "message": f"Platillo \"{nombre}\" creado.",
        }
    resultado = await db.productos.insert_one(documento)
    doc_id = str(getattr(resultado, "inserted_id", "") or "")
    if cantidad > 0:
        try:
            await db.movimientos_inventario.insert_one(
                {
                    "tienda_id": tienda_id,
                    "producto_id": doc_id,
                    "nombre_producto": nombre,
                    "tipo": "entrada",
                    "cantidad": cantidad,
                    "fecha": ahora,
                }
            )
        except Exception:  # noqa: BLE001
            logger.debug("No se registró movimiento de alta", exc_info=True)
    return {
        "id": doc_id,
        "name": nombre,
        "quantity": cantidad,
        "price": precio,
        "message": f"Producto \"{nombre}\" creado.",
    }


async def _crear_productos_agente_lote(
    acciones: list[dict[str, Any]],
    tienda_id: str,
    modo: str,
    ahora: datetime,
    nuevos_anaqueles: dict[str, str],
) -> list[dict[str, Any]]:
    """Crea múltiples productos en lote (1-2 round trips a MongoDB)."""
    if not acciones:
        return []
    db = get_db()
    docs_productos: list[dict[str, Any]] = []
    docs_menu: list[dict[str, Any]] = []
    meta: list[dict[str, Any]] = []
    # Resolvemos shelves en orden (pueden depender de anaqueles recién creados).
    for p in acciones:
        documento, coleccion, nombre, cantidad, precio = await _preparar_producto_agente(
            p, tienda_id, modo, ahora, nuevos_anaqueles
        )
        meta.append(
            {
                "coleccion": coleccion,
                "nombre": nombre,
                "cantidad": cantidad,
                "precio": precio,
            }
        )
        if coleccion == "menu_items":
            docs_menu.append(documento)
        else:
            docs_productos.append(documento)

    def _ids_insert(res: Any, cantidad: int) -> list[str]:
        ids = getattr(res, "inserted_ids", None)
        if ids is None and isinstance(res, list):
            ids = [getattr(x, "inserted_id", "") for x in res]
        if ids is None:
            ids = []
        return [str(x) for x in ids][:cantidad]

    ids_menu: list[str] = []
    ids_prod: list[str] = []
    if docs_menu:
        res = await db.menu_items.insert_many(docs_menu)
        ids_menu = _ids_insert(res, len(docs_menu))
    if docs_productos:
        res = await db.productos.insert_many(docs_productos)
        ids_prod = _ids_insert(res, len(docs_productos))

    movimientos: list[dict[str, Any]] = []
    prod_i = 0
    menu_i = 0
    resultados: list[dict[str, Any]] = []
    for m in meta:
        if m["coleccion"] == "menu_items":
            doc_id = ids_menu[menu_i] if menu_i < len(ids_menu) else ""
            menu_i += 1
            resultados.append(
                {
                    "id": doc_id,
                    "name": m["nombre"],
                    "message": f"Platillo \"{m['nombre']}\" creado.",
                }
            )
        else:
            doc_id = ids_prod[prod_i] if prod_i < len(ids_prod) else ""
            prod_i += 1
            if m["cantidad"] > 0 and doc_id:
                movimientos.append(
                    {
                        "tienda_id": tienda_id,
                        "producto_id": doc_id,
                        "nombre_producto": m["nombre"],
                        "tipo": "entrada",
                        "cantidad": m["cantidad"],
                        "fecha": ahora,
                    }
                )
            resultados.append(
                {
                    "id": doc_id,
                    "name": m["nombre"],
                    "quantity": m["cantidad"],
                    "price": m["precio"],
                    "message": f"Producto \"{m['nombre']}\" creado.",
                }
            )
    if movimientos:
        try:
            await db.movimientos_inventario.insert_many(movimientos)
        except Exception:  # noqa: BLE001
            logger.debug("No se registraron movimientos de alta en lote", exc_info=True)
    return resultados
async def _actualizar_stock_agente(
    p: dict[str, Any], tienda_id: str, modo: str, ahora: datetime
) -> dict[str, Any]:
    ref_id = _primer_texto(p, ("product_id", "productId", "id"))
    ref_nombre = _primer_texto(
        p, ("product_name", "name", "producto", "nombre", "item")
    )
    doc = await _buscar_en_inventario(tienda_id, modo, ref_id, ref_nombre)
    if doc is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"No encontré el producto '{ref_nombre or ref_id or ''}'.",
        )
    nombre = _nombre_doc(doc, modo)
    delta = _numero_opcional(p.get("delta"))
    cantidad_fija = _numero_opcional(
        _primer_valor(
            p,
            (
                "quantity",
                "cantidad",
                "stock",
                "new_quantity",
                "nuevo_stock",
                "nueva_cantidad",
            ),
        )
    )
    db = get_db()
    if modo == "food":
        actual = 1 if bool(doc.get("available", True)) else 0
        if delta is not None:
            nuevo = max(0, int(round(actual + delta)))
        else:
            nuevo = max(0, int(round(cantidad_fija or 0)))
        await db.menu_items.update_one(
            {"_id": doc.get("_id"), "tienda_id": tienda_id},
            {"$set": {"available": nuevo > 0, "updated_at": ahora}},
        )
        return {
            "id": str(doc.get("_id") or ""),
            "name": nombre,
            "stock": nuevo,
            "message": f"Disponibilidad de {nombre}: {'sí' if nuevo > 0 else 'no'}.",
        }

    actual = int(round(_numero_agente(doc.get("cantidad"), 0)))
    if delta is not None:
        nuevo = max(0, int(round(actual + delta)))
    elif cantidad_fija is not None:
        nuevo = max(0, int(round(cantidad_fija)))
    else:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Indica cuánto sumar o restar al stock.",
        )
    await db.productos.update_one(
        {"_id": doc.get("_id"), "tienda_id": tienda_id},
        {"$set": {"cantidad": nuevo, "actualizado_en": ahora}},
    )
    try:
        await db.movimientos_inventario.insert_one(
            {
                "tienda_id": tienda_id,
                "producto_id": str(doc.get("_id") or ""),
                "nombre_producto": nombre,
                "tipo": "entrada" if nuevo >= actual else "salida",
                "cantidad": abs(nuevo - actual),
                "fecha": ahora,
            }
        )
    except Exception:  # noqa: BLE001
        logger.debug("No se registró movimiento de stock", exc_info=True)
    return {
        "id": str(doc.get("_id") or ""),
        "name": nombre,
        "stock": nuevo,
        "message": f"Stock de {nombre}: {actual} → {nuevo}.",
    }


def _items_venta(p: dict[str, Any]) -> list[dict[str, Any]]:
    crudos = p.get("items")
    if isinstance(crudos, dict):
        crudos = [crudos]
    if not isinstance(crudos, list) or not crudos:
        if any(
            k in p
            for k in ("name", "product_name", "product_id", "producto", "nombre")
        ):
            crudos = [p]
        else:
            crudos = []
    salida: list[dict[str, Any]] = []
    for bruto in crudos[:50]:
        if not isinstance(bruto, dict):
            continue
        qty = _numero_opcional(
            _primer_valor(bruto, ("quantity", "cantidad", "qty"))
        )
        salida.append(
            {
                "product_id": _primer_texto(
                    bruto, ("product_id", "productId", "id")
                ),
                "name": _primer_texto(
                    bruto,
                    ("name", "product_name", "nombre", "producto", "item"),
                ),
                "quantity": max(1, int(round(qty or 1))),
                "price": _numero_opcional(
                    _primer_valor(
                        bruto,
                        (
                            "price",
                            "precio",
                            "precio_unitario",
                            "unit_price",
                            "new_price",
                        ),
                    )
                ),
            }
        )
    return salida


async def _registrar_venta_agente(
    p: dict[str, Any],
    tienda_id: str,
    modo: str,
    usuario: dict[str, Any],
    ahora: datetime,
) -> dict[str, Any]:
    items = _items_venta(p)
    db = get_db()

    if modo == "livestock":
        vendidos: list[str] = []
        for item in items:
            animal = await _resolver_animal_agente(
                tienda_id, item.get("product_id"), item.get("name")
            )
            if animal is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail=f"No encontré el animal '{item.get('name') or item.get('product_id') or ''}'.",
                )
            precio = item.get("price")
            if precio is None:
                precio = _numero_agente(p.get("paid"), 0)
            await db.livestock.update_one(
                {"_id": animal.get("_id"), "tienda_id": tienda_id},
                {
                    "$set": {
                        "status": "sold",
                        "sale_price": round(float(precio or 0), 2),
                        "sold_at": ahora,
                        "updated_at": ahora,
                    }
                },
            )
            vendidos.append(_nombre_doc(animal, "livestock"))
        return {
            "items": vendidos,
            "message": f"Animal(es) vendido(s): {', '.join(vendidos)}.",
        }

    factura_items: list[FacturaItem] = []
    for item in items:
        doc = await _buscar_en_inventario(
            tienda_id, modo, item.get("product_id"), item.get("name")
        )
        if doc is not None:
            nombre = _nombre_doc(doc, modo) or item.get("name") or "Producto"
            if modo == "food":
                product_id = None
                libre = True
                precio = item.get("price")
                if precio is None:
                    precio = _numero_agente(doc.get("price"), 0)
            else:
                product_id = str(doc.get("_id") or "")
                libre = bool(doc.get("is_free_item", False))
                precio = item.get("price")
                if precio is None:
                    precio = _numero_agente(doc.get("precio_venta"), 0)
        else:
            if item.get("price") is None or not item.get("name"):
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail=(
                        "No encontré el producto "
                        f"'{item.get('name') or item.get('product_id') or ''}'."
                    ),
                )
            product_id = None
            libre = True
            nombre = str(item.get("name"))
            precio = item.get("price")
        factura_items.append(
            FacturaItem(
                producto_id=product_id,
                nombre=str(nombre)[:160],
                cantidad=max(1, int(item.get("quantity") or 1)),
                precio_unitario=max(0.0, round(float(precio or 0), 2)),
                is_free_item=libre,
            )
        )

    monto = _numero_opcional(
        _primer_valor(
            p,
            (
                "paid",
                "monto_recibido",
                "amount_received",
                "recibido",
                "cash",
                "efectivo",
            ),
        )
    )
    creado_por, rol = identidad_usuario(usuario)
    venta = await registrar_cobro(
        factura_items,
        usuario_id=str(usuario.get("_id") or ""),
        tienda_id=tienda_id,
        monto_recibido=monto,
        entry_method="manual",
        created_by=creado_por,
        created_by_role=rol,
    )
    total = round(_numero_agente(venta.get("total"), 0), 2)
    folio = str(venta.get("folio") or "")
    return {
        "id": str(venta.get("_id") or ""),
        "folio": folio,
        "total": total,
        "message": f"Venta {folio} registrada por ${total:.2f}.",
    }


async def _agregar_deuda_agente(
    p: dict[str, Any],
    tienda_id: str,
    usuario: dict[str, Any],
    ahora: datetime,
) -> dict[str, Any]:
    db = get_db()
    nombre = " ".join(str(p.get("name") or "").split())
    monto = round(_numero_agente(p.get("amount"), 0), 2)
    if monto <= 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Indica cuánto debe (monto mayor a 0).",
        )
    nombre_lower = nombre.casefold()
    creado_por, rol = identidad_usuario(usuario)
    existente = await db.debtors.find_one(
        {"tienda_id": tienda_id, "name_lower": nombre_lower}
    )
    if existente is not None:
        await db.debtors.update_one(
            {"_id": existente.get("_id"), "tienda_id": tienda_id},
            {
                "$inc": {"total_debt": monto},
                "$set": {
                    "updated_at": ahora,
                    "ultimo_movimiento_por": creado_por,
                    "ultimo_movimiento_rol": rol,
                },
            },
        )
        doc_id = str(existente.get("_id") or "")
    else:
        documento = {
            "tienda_id": tienda_id,
            "name": nombre,
            "name_lower": nombre_lower,
            "reason": p.get("reason"),
            "telefono": p.get("phone"),
            "items": [],
            "total_debt": monto,
            "payments": [],
            "created_at": ahora,
            "updated_at": ahora,
            "created_by": creado_por,
            "created_by_role": rol,
        }
        resultado = await db.debtors.insert_one(documento)
        doc_id = str(getattr(resultado, "inserted_id", "") or "")
    return {
        "id": doc_id,
        "name": nombre,
        "amount": monto,
        "message": f"Fiado de {nombre} anotado por ${monto:.2f}.",
    }


async def _crear_animal_agente(
    p: dict[str, Any], tienda_id: str, ahora: datetime
) -> dict[str, Any]:
    nombre = " ".join(str(p.get("name") or "").split())
    sexo = str(p.get("sex") or "unknown").strip().lower()
    sexo = {
        "female": "female",
        "hembra": "female",
        "f": "female",
        "male": "male",
        "macho": "male",
        "m": "male",
        "unknown": "unknown",
        "desconocido": "unknown",
        "": "unknown",
    }.get(sexo, "unknown")
    documento = {
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "business_mode": "livestock",
        "tag_id": nombre,
        "species": (_primer_texto(p, ("species", "especie")) or "Borrego"),
        "breed": _primer_texto(p, ("breed", "raza")) or "",
        "weight_kg": max(
            0.0, round(_numero_agente(p.get("weight_kg"), 0), 2)
        ),
        "birth_date": None,
        "photo_base64": None,
        "notes": p.get("notes"),
        "status": "active",
        "sale_price": None,
        "sold_at": None,
        "sex": sexo,
        "mother_id": None,
        "father_id": None,
        "next_step": None,
        "next_step_note": None,
        "next_step_date": None,
        "created_at": ahora,
        "updated_at": ahora,
    }
    resultado = await get_db().livestock.insert_one(documento)
    return {
        "id": str(getattr(resultado, "inserted_id", "") or ""),
        "name": nombre,
        "message": f"Animal \"{nombre}\" registrado.",
    }


async def _sumar_ventas_agente(filtro: dict[str, Any]) -> tuple[float, int]:
    db = get_db()
    try:
        pipeline = [
            {"$match": filtro},
            {
                "$group": {
                    "_id": None,
                    "total": {"$sum": "$total"},
                    "numero_ventas": {"$sum": 1},
                }
            },
        ]
        if hasattr(db.ventas_cuentas, "aggregate"):
            docs = await db.ventas_cuentas.aggregate(pipeline).to_list(1)
            if docs:
                return (
                    round(float(docs[0].get("total") or 0), 2),
                    int(docs[0].get("numero_ventas") or 0),
                )
    except Exception:  # noqa: BLE001
        pass
    try:
        docs = await _docs_agente(
            db.ventas_cuentas, filtro, limite=5000
        )
        return (
            round(sum(float(d.get("total") or 0) for d in docs), 2),
            len(docs),
        )
    except Exception:  # noqa: BLE001
        return 0.0, 0


async def _resumen_agente(
    tienda_id: str, modo: str, lang: str, periodo: Optional[str] = None
) -> dict[str, Any]:
    db = get_db()
    tz_nombre: Optional[str] = None
    try:
        if ObjectId.is_valid(tienda_id):
            tienda = await db.negocios.find_one(
                {"_id": ObjectId(tienda_id)}, {"timezone": 1}
            )
            tz_nombre = (tienda or {}).get("timezone")
    except Exception:  # noqa: BLE001
        tz_nombre = None
    local = ahora_local(tz_nombre)
    hoy_str = local.strftime("%Y-%m-%d")
    inicio_semana = local.date() - timedelta(days=local.weekday())
    fin_semana = inicio_semana + timedelta(days=6)
    mes_str = local.strftime("%Y-%m")
    base = filtro_modo(tienda_id, modo) if ObjectId.is_valid(tienda_id) else {"tienda_id": tienda_id}
    hoy_total, hoy_num = await _sumar_ventas_agente({**base, "dia_str": hoy_str})
    semana_total, semana_num = await _sumar_ventas_agente(
        {
            **base,
            "dia_str": {
                "$gte": inicio_semana.isoformat(),
                "$lte": fin_semana.isoformat(),
            },
        }
    )
    mes_total, mes_num = await _sumar_ventas_agente({**base, "mes_str": mes_str})

    productos = stock_bajo = deudores = animales = anaqueles = 0
    deuda_total = 0.0
    try:
        if modo == "food":
            docs = await _docs_agente(db.menu_items, {"tienda_id": tienda_id}, limite=5000)
            productos = len(docs)
        elif modo == "livestock":
            docs = await _docs_agente(db.livestock, {"tienda_id": tienda_id}, limite=5000)
            animales = len([d for d in docs if str(d.get("status") or "active") == "active"])
        else:
            docs = await _docs_agente(
                db.productos, _filtro_inventario(tienda_id, modo), limite=5000
            )
            productos = len(docs)
            stock_bajo = len(
                [d for d in docs if _numero_agente(d.get("cantidad"), 0) <= 5]
            )
            if modo == "retail":
                deudores_docs = await _docs_agente(
                    db.debtors, {"tienda_id": tienda_id}, limite=5000
                )
                deudores = len(
                    [d for d in deudores_docs if _numero_agente(d.get("total_debt"), 0) > 0]
                )
                deuda_total = round(
                    sum(float(d.get("total_debt") or 0) for d in deudores_docs), 2
                )
            if modo == "hardware":
                estantes = await _docs_agente(
                    db.hardware_shelves, filtro_anaqueles(tienda_id), limite=5000
                )
                anaqueles = len(estantes)
    except Exception:  # noqa: BLE001
        logger.debug("No se pudieron contar registros para el resumen", exc_info=True)

    datos = {
        "hoy": {"total": hoy_total, "ventas": hoy_num},
        "semana": {"total": semana_total, "ventas": semana_num},
        "mes": {"total": mes_total, "ventas": mes_num},
        "productos": productos,
        "stock_bajo": stock_bajo,
        "deudores": deudores,
        "deuda_total": deuda_total,
        "animales": animales,
        "anaqueles": anaqueles,
    }
    pista = _normalizar_nombre(periodo or "")
    if any(x in pista for x in ("stock", "inventario", "existencia")):
        if lang == "en":
            result = f"Products: {productos} · Low stock: {stock_bajo}"
        elif lang == "ur":
            result = f"مصنوعات: {productos} · کم اسٹاک: {stock_bajo}"
        else:
            result = f"Productos: {productos} · Stock bajo: {stock_bajo}"
    elif any(x in pista for x in ("deuda", "fiado", "cobrar", "debt")):
        if lang == "en":
            result = f"Receivable: ${deuda_total:.2f} across {deudores} customers"
        elif lang == "ur":
            result = f"وصول طلب: ${deuda_total:.2f} · {deudores} گاہک"
        else:
            result = f"Por cobrar: ${deuda_total:.2f} en {deudores} clientes"
    elif any(x in pista for x in ("animal", "ganado", "livestock")):
        if lang == "en":
            result = f"Active livestock: {animales}"
        elif lang == "ur":
            result = f"فعال مویشی: {animales}"
        else:
            result = f"Animales activos: {animales}"
    elif any(x in pista for x in ("anaquel", "shelf")):
        if lang == "en":
            result = f"Hardware shelves: {anaqueles}"
        elif lang == "ur":
            result = f"شیلف: {anaqueles}"
        else:
            result = f"Anaqueles: {anaqueles}"
    else:
        if lang == "en":
            result = (
                f"Today: ${hoy_total:.2f} in {hoy_num} sales · "
                f"Week: ${semana_total:.2f} · Month: ${mes_total:.2f}"
            )
        elif lang == "ur":
            result = (
                f"آج: ${hoy_total:.2f} ({hoy_num}) · "
                f"ہفتہ: ${semana_total:.2f} · مہینہ: ${mes_total:.2f}"
            )
        else:
            result = (
                f"Hoy: ${hoy_total:.2f} en {hoy_num} ventas · "
                f"Semana: ${semana_total:.2f} · Mes: ${mes_total:.2f}"
            )
    return {"result": result, "data": datos}


# ------------------------- Validación de acciones ---------------------------
def _error_accion(
    indice: int, campo: str, detalle: str, modo: str, tienda_id: str
) -> HTTPException:
    logger.warning(
        "Acción rechazada (400): campo=actions[%s].%s detalle=%s modo=%s tienda=%s",
        indice,
        campo,
        detalle,
        modo,
        tienda_id,
    )
    return HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail=f"Acción {indice + 1}: {detalle}",
    )


def _validar_accion_agente(
    tipo: str, p: dict[str, Any], modo: str, indice: int, tienda_id: str
) -> None:
    if tipo == "create_category":
        nombre = _primer_texto(
            p,
            (
                "name",
                "nombre",
                "category",
                "categoria",
                "section",
                "seccion",
            ),
        )
        if not nombre:
            raise _error_accion(
                indice,
                "payload.name",
                "Escribe el nombre de la categoría.",
                modo,
                tienda_id,
            )
        if len(nombre) > 80:
            raise _error_accion(
                indice,
                "payload.name",
                "El nombre de la categoría es demasiado largo (máximo 80 caracteres).",
                modo,
                tienda_id,
            )
    elif tipo == "create_shelf":
        if modo != "hardware":
            raise _error_accion(
                indice,
                "type",
                "Los anaqueles solo están disponibles en modo Ferretería.",
                modo,
                tienda_id,
            )
        if not _primer_texto(p, ("name", "nombre", "shelf", "anaquel")):
            raise _error_accion(
                indice,
                "payload.name",
                "Escribe el nombre del anaquel.",
                modo,
                tienda_id,
            )
    elif tipo == "create_product":
        if modo == "livestock":
            raise _error_accion(
                indice,
                "type",
                "En modo Ganado usa create_livestock.",
                modo,
                tienda_id,
            )
        if not _primer_texto(p, ("name", "nombre", "product_name")):
            raise _error_accion(
                indice,
                "payload.name",
                "Falta el nombre del producto.",
                modo,
                tienda_id,
            )
    elif tipo == "update_stock":
        if modo == "livestock":
            raise _error_accion(
                indice,
                "type",
                "El ajuste de stock no está disponible en modo Ganado.",
                modo,
                tienda_id,
            )
        if not (
            _primer_texto(p, ("product_id", "productId", "id"))
            or _primer_texto(p, ("product_name", "name", "producto", "nombre"))
        ):
            raise _error_accion(
                indice,
                "payload.product_name",
                "Falta el producto al que ajustarás el stock.",
                modo,
                tienda_id,
            )
        if p.get("delta") is None and p.get("quantity") is None:
            raise _error_accion(
                indice,
                "payload.delta",
                "Indica cuánto sumar o restar al stock.",
                modo,
                tienda_id,
            )
    elif tipo == "register_sale":
        items = _items_venta(p)
        if not items:
            raise _error_accion(
                indice,
                "payload.items",
                "La venta necesita al menos un producto.",
                modo,
                tienda_id,
            )
        for j, item in enumerate(items):
            if not (item.get("product_id") or item.get("name")):
                raise _error_accion(
                    indice,
                    f"payload.items[{j}].name",
                    "Falta el nombre del producto vendido.",
                    modo,
                    tienda_id,
                )
    elif tipo == "add_debt":
        if modo != "retail":
            raise _error_accion(
                indice,
                "type",
                "El fiado solo está disponible en Modo Tienda.",
                modo,
                tienda_id,
            )
        if not _primer_texto(p, ("name", "person", "persona", "cliente", "nombre")):
            raise _error_accion(
                indice,
                "payload.name",
                "Falta el nombre de la persona para el fiado.",
                modo,
                tienda_id,
            )
        if _numero_agente(p.get("amount"), 0) <= 0:
            raise _error_accion(
                indice,
                "payload.amount",
                "Indica cuánto debe (monto mayor a 0).",
                modo,
                tienda_id,
            )
    elif tipo == "create_livestock":
        if modo != "livestock":
            raise _error_accion(
                indice,
                "type",
                "El ganado solo está disponible en modo Ganado.",
                modo,
                tienda_id,
            )
        if not _primer_texto(p, ("name", "tag_id", "arete", "nombre")):
            raise _error_accion(
                indice,
                "payload.name",
                "Falta el arete o nombre del animal.",
                modo,
                tienda_id,
            )
    elif tipo == "calculate":
        expresion = _primer_texto(
            p, ("expression", "expresion", "text", "query", "operacion")
        )
        if not expresion:
            raise _error_accion(
                indice,
                "expression",
                "Falta la expresión matemática.",
                modo,
                tienda_id,
            )
        try:
            _evaluar_expresion(expresion)
        except ValueError as exc:
            raise _error_accion(
                indice, "expression", str(exc), modo, tienda_id
            ) from exc


# -------------------------- Respuesta y /agent ------------------------------
def _normalizar_accion_agente(
    bruto: Any, modo: str, lang: str
) -> Optional[VoiceAgentAction]:
    if not isinstance(bruto, dict):
        return None
    tipo = str(
        bruto.get("type") or TIPOS_AGENTE.get(modo, "create_product")
    ).strip().lower()
    tipo = _ALIAS_TIPOS.get(tipo, tipo)
    if tipo not in TIPOS_PERMITIDOS:
        logger.warning("Acción ignorada: type=%s", tipo)
        return None
    p = _normalizar_payload_accion(tipo, bruto.get("payload"), modo)
    expression = None
    result: Any = None
    if tipo == "calculate":
        expression = (
            _texto_agente(bruto.get("expression"))
            or _texto_agente(p.get("expression"))
            or _texto_agente(bruto.get("payload"))
        )
        p["expression"] = expression
        if expression:
            try:
                result = _evaluar_expresion(expression)
                p["result"] = result
            except ValueError:
                result = None
    faltantes = _faltantes_accion(tipo, p, bruto)
    summary = _texto_agente(bruto.get("summary")) or _resumen_accion(
        tipo, p, lang
    )
    if tipo == "calculate" and result is not None:
        summary = f"{expression} = {_formatear_numero(float(result))}"
    return VoiceAgentAction(
        type=tipo,
        summary=summary,
        expression=expression,
        result=result,
        payload=p,
        missing_fields=faltantes,
    )


@router.post("/agent", response_model=VoiceAgentResponse)
async def agente_voz(
    payload: VoiceAgentRequest,
    modo: str = Depends(get_current_modo),
    tienda_id: str = Depends(get_current_tienda),
) -> VoiceAgentResponse:
    """Asistente conversacional: entiende, propone acciones y calcula."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )
    lang = payload.lang if payload.lang in ("es", "en", "ur") else "es"
    texto_dictado = payload.text.strip()
    contexto_txt, _ = await _cargar_contexto_agente(tienda_id, modo)
    historial = _historial_limpio(payload.history)
    try:
        datos = await _chat_json(
            texto_dictado,
            _sistema_agente(modo, lang, contexto_txt),
            "No se pudo entender el mensaje. Intenta de nuevo.",
            history=historial,
        )
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El asistente tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar el mensaje del agente")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender el mensaje. Intenta de nuevo.",
        ) from exc

    if not isinstance(datos, dict):
        datos = {}
    brutas = datos.get("actions")
    if not isinstance(brutas, list):
        brutas = []
    acciones: list[VoiceAgentAction] = []
    for bruta in brutas[:20]:
        accion = _normalizar_accion_agente(bruta, modo, lang)
        if accion is not None:
            acciones.append(accion)

    for accion in acciones:
        if accion.type == "query_summary":
            if isinstance(tienda_id, str) and ObjectId.is_valid(tienda_id):
                resumen = await _resumen_agente(
                    tienda_id,
                    modo,
                    lang,
                    str((accion.payload or {}).get("period") or ""),
                )
                accion.result = resumen["result"]
                accion.payload["summary"] = resumen["data"]
                accion.payload["period"] = (
                    (accion.payload or {}).get("period") or "hoy"
                )
                accion.summary = resumen["result"]
            else:
                accion.result = _etiqueta(
                    lang,
                    "No hay datos disponibles.",
                    "No data available.",
                    "کوئی ڈیٹا دستیاب نہیں۔",
                )
                accion.summary = accion.result

    reply = _texto_agente(datos.get("reply")) or ""
    if not reply:
        if len(acciones) == 1 and acciones[0].type == "calculate":
            if acciones[0].result is not None:
                reply = (
                    f"{acciones[0].expression} = "
                    f"{_formatear_numero(float(acciones[0].result))}"
                )
            else:
                reply = _etiqueta(
                    lang,
                    "No pude calcular esa expresión.",
                    "I couldn't calculate that expression.",
                    "میں یہ حساب نہیں کر سکا۔",
                )
        elif len(acciones) == 1 and acciones[0].type == "query_summary":
            reply = str(acciones[0].result or "")
        elif acciones:
            reply = _etiqueta(
                lang,
                f"Preparé {len(acciones)} acción(es). Revisa y confirma.",
                f"I prepared {len(acciones)} action(s). Review and confirm.",
                f"میں نے {len(acciones)} اقدام تیار کیے ہیں۔ دیکھ کر تصدیق کریں۔",
            )
        else:
            reply = _etiqueta(
                lang,
                "No detecté ninguna acción. ¿Puedes darme más detalle?",
                "I didn't detect any action. Can you give me more detail?",
                "مجھے کوئی اقدام نہیں ملا۔ کیا آپ مزید تفصیل بتا سکتے ہیں؟",
            )
    needs_clarification = bool(datos.get("needs_clarification"))
    if not brutas and reply.rstrip().endswith(("?", "؟")):
        needs_clarification = True
    return VoiceAgentResponse(
        reply=reply,
        needs_clarification=needs_clarification,
        actions=acciones,
    )


@router.post("/agent/confirm", response_model=VoiceAgentConfirmOut)
async def confirmar_agente_voz(
    payload: VoiceAgentConfirmRequest,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
    usuario: dict = Depends(get_current_user),
) -> VoiceAgentConfirmOut:
    """Ejecuta en orden las acciones confirmadas por el usuario (sin Groq)."""
    try:
        acciones: list[tuple[str, dict[str, Any]]] = []
        for indice, accion in enumerate(payload.actions):
            tipo = _ALIAS_TIPOS.get(
                accion.type.strip().lower(), accion.type.strip().lower()
            )
            if tipo not in TIPOS_PERMITIDOS:
                logger.warning(
                    "Confirmación rechazada (400): campo=actions[%s].type valor=%s modo=%s tienda=%s",
                    indice,
                    accion.type,
                    modo,
                    tienda_id,
                )
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=(
                        f"Acción {indice + 1}: tipo de acción no permitido "
                        f"({accion.type})."
                    ),
                )
            p = dict(accion.payload or {})
            if accion.type.strip().lower() == "calculate" or tipo == "calculate":
                if accion.expression and not p.get("expression"):
                    p["expression"] = accion.expression
            _validar_accion_agente(tipo, p, modo, indice, tienda_id)
            acciones.append((tipo, p))

        ahora = datetime.now(timezone.utc)
        resultados: list[dict[str, Any]] = []
        nuevos_anaqueles: dict[str, str] = {}
        saved = 0
        tipos_ejecutados: list[str] = []

        async def _flush_productos(
            buffer: list[tuple[int, dict[str, Any]]],
        ) -> None:
            nonlocal saved
            if not buffer:
                return
            # Lote: una sola ida a MongoDB para N productos.
            datos_lote = await _crear_productos_agente_lote(
                [p for _, p in buffer],
                tienda_id,
                modo,
                ahora,
                nuevos_anaqueles,
            )
            for (indice_original, _), datos in zip(buffer, datos_lote):
                saved += 1
                tipos_ejecutados.append("create_product")
                resultados.append(
                    {
                        "index": indice_original,
                        "type": "create_product",
                        "message": str(datos.get("message") or ""),
                        **{
                            k: v
                            for k, v in datos.items()
                            if k not in {"message"} and v is not None
                        },
                    }
                )
            buffer.clear()

        pendientes_productos: list[tuple[int, dict[str, Any]]] = []
        for indice, (tipo, p) in enumerate(acciones):
            try:
                if tipo == "create_product":
                    pendientes_productos.append((indice, p))
                    continue
                # Antes de otra acción, vaciamos productos acumulados para
                # preservar el orden (ej. shelf -> product).
                await _flush_productos(pendientes_productos)

                if tipo == "create_category":
                    datos = await _crear_categoria_agente(
                        p, tienda_id, modo, ahora, nuevos_anaqueles
                    )
                    if not datos.get("reused"):
                        saved += 1
                elif tipo == "create_shelf":
                    datos = await _crear_anaquel_agente(
                        p, tienda_id, modo, ahora, nuevos_anaqueles
                    )
                    saved += 1
                elif tipo == "update_stock":
                    datos = await _actualizar_stock_agente(
                        p, tienda_id, modo, ahora
                    )
                    saved += 1
                elif tipo == "register_sale":
                    datos = await _registrar_venta_agente(
                        p, tienda_id, modo, usuario, ahora
                    )
                    saved += 1
                elif tipo == "add_debt":
                    datos = await _agregar_deuda_agente(
                        p, tienda_id, usuario, ahora
                    )
                    saved += 1
                elif tipo == "create_livestock":
                    datos = await _crear_animal_agente(p, tienda_id, ahora)
                    saved += 1
                elif tipo == "calculate":
                    expression = _primer_texto(
                        p, ("expression", "expresion", "text")
                    )
                    valor = _evaluar_expresion(expression)
                    message = f"{expression} = {_formatear_numero(float(valor))}"
                    datos = {
                        "expression": expression,
                        "result": valor,
                        "message": message,
                    }
                else:  # query_summary
                    resumen = await _resumen_agente(
                        tienda_id, modo, "es", str(p.get("period") or "")
                    )
                    datos = {
                        "result": resumen["result"],
                        "data": resumen["data"],
                        "message": resumen["result"],
                    }
                tipos_ejecutados.append(tipo)
                resultados.append(
                    {
                        "index": indice,
                        "type": tipo,
                        "message": str(datos.get("message") or ""),
                        **{
                            k: v
                            for k, v in datos.items()
                            if k not in {"message"} and v is not None
                        },
                    }
                )
            except HTTPException:
                raise
            except Exception as exc:  # noqa: BLE001
                logger.exception(
                    "No se pudo ejecutar la acción %s (%s)", indice, tipo
                )
                raise HTTPException(
                    status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                    detail=(
                        f"No se pudo ejecutar la acción {indice + 1} ({tipo}): "
                        f"{exc}. Guardados antes del error: {saved}."
                    ),
                ) from exc

        await _flush_productos(pendientes_productos)
        resultados.sort(key=lambda r: int(r.get("index", 0)))

        solo_registros = bool(tipos_ejecutados) and all(
            t in {"create_category", "create_product", "create_livestock", "create_shelf"}
            for t in tipos_ejecutados
        )
        if saved == 0:
            message = "Listo."
            if resultados:
                message = str(resultados[-1].get("message") or "Listo.")
        elif solo_registros:
            message = f"Listo: {saved} registros guardados."
        else:
            message = f"Listo: {saved} acciones ejecutadas."

        if saved > 0:
            try:
                await registrar_auditoria(
                    "voice_agent_confirm",
                    actor=usuario,
                    store_id=tienda_id,
                    details={"count": saved, "types": tipos_ejecutados, "business_mode": modo},
                )
            except Exception:  # noqa: BLE001
                logger.exception("No se pudo auditar la confirmación del agente")

        return VoiceAgentConfirmOut(
            saved_count=saved,
            message=message,
            results=resultados,
        )
    except HTTPException:
        raise
    except Exception as exc:  # noqa: BLE001
        logger.exception("Error inesperado en confirmación de agente")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Error al guardar: {exc}",
        ) from exc

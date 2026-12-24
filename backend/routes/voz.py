"""Dictado de voz: transcripción con Groq Whisper desde el backend.

El audio se envía a Groq con la clave del servidor (nunca al navegador) y se
usa el vocabulario de la tienda como `prompt` para reconocer marcas y nombres
exactos de productos.
"""

from __future__ import annotations

import logging
import re
import unicodedata
from datetime import datetime, timezone
from typing import Any, Optional

import httpx
from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status

from .. import config
from ..auditoria import registrar_auditoria
from ..database import get_db
from ..dependencies import (
    get_current_modo,
    get_current_tienda,
    get_current_user,
    require_modo,
)
from ..ferreteria_service import filtro_anaqueles, nombre_anaquel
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
    CATEGORIA_GENERAL,
)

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


async def _chat_json(texto: str, sistema: str, generico: str) -> dict:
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
# Agente de registros en ráfaga (burbuja de IA)
# ---------------------------------------------------------------------------
TIPOS_AGENTE = {
    "retail": "create_product",
    "hardware": "create_product",
    "food": "create_menu_item",
    "livestock": "create_animal",
}

_GIRO_AGENTE = {
    "retail": "tienda de abarrotes",
    "hardware": "ferretería",
    "food": "restaurante / comida",
    "livestock": "rancho / ganado",
}

_PLANTILLA_AGENTE = """Eres el asistente de registros de un punto de venta.
El negocio está en modo __MODO__ (__GIRO__).

Convierte la frase del usuario en una LISTA de registros nuevos.
Devuelve SOLO un objeto JSON con esta forma:
{"reply": "texto corto", "actions": [
  {"type": "__TIPO__",
   "payload": {"name": "texto", "quantity": 1, "price": 0,
               "unit": "pza", "category": null, "notes": null,
               "species": null, "breed": null, "sex": null,
               "weight_kg": null},
   "missing_fields": []}
]}

Reglas obligatorias:
- En este modo el type SIEMPRE es "__TIPO__".
- Crea UN action por CADA artículo, platillo o animal enumerado.
  Nunca descartes los demás por uno incompleto.
- No inventes nombres, precios ni cantidades. Si falta un dato ponlo
  null y agrégalo a missing_fields ("name", "price" o "quantity").
- quantity son las existencias o unidades; price es el precio unitario.
- Para animales: name es el arete/nombre, usa species, breed, sex y
  weight_kg si se mencionan. Para platillos: name y price.
- Si la frase no enumera registros nuevos, devuelve "actions": [].
- Máximo 30 actions.
- El reply debe estar en el idioma __LANG__ (es, en, ur).

Ejemplo: "Tengo 15 cocas de 600 a 18, 8 galletas Marías a 20"
{"reply": "Detecté 2 registros", "actions": [
 {"type": "create_product",
  "payload": {"name": "Coca-Cola 600", "quantity": 15, "price": 18,
              "unit": "pza"},
  "missing_fields": []},
 {"type": "create_product",
  "payload": {"name": "Galletas Marías", "quantity": 8, "price": 20,
              "unit": "pza"},
  "missing_fields": []}
]}
"""


def _sistema_agente(modo: str, lang: str) -> str:
    tipo = TIPOS_AGENTE.get(modo, "create_product")
    return (
        _PLANTILLA_AGENTE.replace("__MODO__", modo)
        .replace("__GIRO__", _GIRO_AGENTE.get(modo, modo))
        .replace("__TIPO__", tipo)
        .replace("__LANG__", lang)
    )


def _texto_agente(valor: Any) -> Optional[str]:
    if valor is None:
        return None
    limpio = str(valor).strip()
    return limpio or None


def _numero_agente(valor: Any, defecto: float = 0) -> float:
    if valor is None:
        return defecto
    try:
        return round(float(str(valor).replace(",", ".")), 3)
    except (TypeError, ValueError):
        return defecto


def _numero_opcional(valor: Any) -> Optional[float]:
    """Número del dictado o None si falta / no se entiende."""
    if valor is None:
        return None
    try:
        return round(float(str(valor).replace(",", ".")), 3)
    except (TypeError, ValueError):
        return None


@router.post("/agent", response_model=VoiceAgentResponse)
async def agente_voz(
    payload: VoiceAgentRequest,
    modo: str = Depends(get_current_modo),
) -> VoiceAgentResponse:
    """Detecta varios registros en una sola frase (sin guardarlos aún)."""
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El dictado no está configurado en el servidor.",
        )
    lang = payload.lang if payload.lang in ("es", "en", "ur") else "es"
    texto_dictado = payload.text.strip()
    try:
        datos = await _chat_json(
            texto_dictado,
            _sistema_agente(modo, lang),
            "No se pudo entender la lista. Intenta de nuevo.",
        )
    except HTTPException:
        raise
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="El asistente tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar la ráfaga")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender la lista. Intenta de nuevo.",
        ) from exc

    tipo = TIPOS_AGENTE.get(modo, "create_product")
    acciones: list[VoiceAgentAction] = []
    for bruta in (datos.get("actions") or [])[:30]:
        if not isinstance(bruta, dict):
            continue
        crudo = bruta.get("payload")
        p = crudo if isinstance(crudo, dict) else {}
        nombre = _texto_agente(p.get("name") or p.get("tag_id")) or ""
        cantidad = _numero_opcional(p.get("quantity"))
        precio = _numero_opcional(p.get("price"))
        faltantes: list[str] = []
        for campo in bruta.get("missing_fields") or []:
            limpio = _texto_agente(campo)
            if limpio and limpio not in faltantes:
                faltantes.append(limpio)
        if not nombre and "name" not in faltantes:
            faltantes.append("name")
        if precio is None and "price" not in faltantes:
            faltantes.append("price")
        if cantidad is None and "quantity" not in faltantes:
            faltantes.append("quantity")

        acciones.append(
            VoiceAgentAction(
                type=tipo,
                payload={
                    "name": nombre,
                    "quantity": cantidad if cantidad is not None else 1,
                    "price": precio,
                    "unit": _texto_agente(p.get("unit")),
                    "category": _texto_agente(p.get("category")),
                    "notes": _texto_agente(p.get("notes")),
                    "species": _texto_agente(p.get("species")),
                    "breed": _texto_agente(p.get("breed")),
                    "sex": _texto_agente(p.get("sex")),
                    "weight_kg": (
                        _numero_agente(p.get("weight_kg"), 0)
                        if p.get("weight_kg") is not None
                        else None
                    ),
                },
                missing_fields=faltantes,
            )
        )

    respuesta = _texto_agente(datos.get("reply")) or (
        f"Detecté {len(acciones)} registros" if acciones else "No detecté registros nuevos."
    )
    return VoiceAgentResponse(reply=respuesta, actions=acciones)


@router.post("/agent/confirm", response_model=VoiceAgentConfirmOut)
async def confirmar_agente_voz(
    payload: VoiceAgentConfirmRequest,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
    usuario: dict = Depends(get_current_user),
) -> VoiceAgentConfirmOut:
    """Guarda el lote editado con insert_many, siempre en la tienda actual."""
    esperado = TIPOS_AGENTE.get(modo, "create_product")
    for indice, accion in enumerate(payload.actions):
        if accion.type != esperado:
            logger.warning(
                "Confirmación rechazada (400): campo=actions[%s].type "
                "valor=%s esperado=%s modo=%s tienda=%s",
                indice,
                accion.type,
                esperado,
                modo,
                tienda_id,
            )
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Los registros no corresponden al giro actual.",
            )

    ahora = datetime.now(timezone.utc)
    documentos: list[dict[str, Any]] = []
    for indice, accion in enumerate(payload.actions):
        p = accion.payload or {}
        nombre = str(p.get("name") or "").strip()
        if not nombre:
            logger.warning(
                "Confirmación rechazada (400): campo=actions[%s].payload.name "
                "modo=%s tienda=%s",
                indice,
                modo,
                tienda_id,
            )
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Completa el nombre del registro {indice + 1} antes "
                    "de guardar."
                ),
            )
        cantidad = max(0, int(round(_numero_agente(p.get("quantity"), 1))))
        precio = max(0.0, round(_numero_agente(p.get("price"), 0), 2))
        unidad = _texto_agente(p.get("unit")) or "pza"
        if unidad not in ("pza", "metro", "kg", "litro", "caja", "bulto"):
            unidad = "pza"
        notas = _texto_agente(p.get("notes"))

        if modo in ("retail", "hardware"):
            categoria = _texto_agente(p.get("category")) or (
                "Ferretería" if modo == "hardware" else CATEGORIA_GENERAL
            )
            documentos.append(
                {
                    "tienda_id": tienda_id,
                    "store_id": tienda_id,
                    "business_mode": modo,
                    "nombre": nombre,
                    "codigo_barras": None,
                    "cantidad": cantidad,
                    "precio_venta": precio,
                    "categoria": categoria,
                    "especificaciones": None,
                    "needs_completion": precio <= 0,
                    "is_free_item": False,
                    "client_tx_id": None,
                    "modulo": modo,
                    "sku": None,
                    "brand": None,
                    "size_spec": None,
                    "location": None,
                    "shelf_id": None,
                    "unit_type": unidad,
                    "bulk_pack_size": None,
                    "supplier": None,
                    "min_stock": None,
                    "busqueda": f"{nombre} {categoria}".casefold(),
                    "actualizado_en": ahora,
                }
            )
        elif modo == "food":
            categoria = _texto_agente(p.get("category")) or "General"
            documentos.append(
                {
                    "tienda_id": tienda_id,
                    "store_id": tienda_id,
                    "business_mode": "food",
                    "name": nombre,
                    "category": categoria,
                    "price": precio,
                    "cost": 0.0,
                    "available": True,
                    "modifier_groups": [],
                    "notes": notas,
                    "created_at": ahora,
                    "updated_at": ahora,
                }
            )
        else:
            sexo = _texto_agente(p.get("sex")) or "unknown"
            if sexo not in ("female", "male", "unknown"):
                sexo = "unknown"
            documentos.append(
                {
                    "tienda_id": tienda_id,
                    "store_id": tienda_id,
                    "business_mode": "livestock",
                    "tag_id": nombre,
                    "species": _texto_agente(p.get("species")) or "Borrego",
                    "breed": _texto_agente(p.get("breed")) or "",
                    "weight_kg": max(
                        0.0, _numero_agente(p.get("weight_kg"), 0)
                    ),
                    "birth_date": None,
                    "photo_base64": None,
                    "notes": notas,
                    "status": "active",
                    "sale_price": None,
                    "sold_at": None,
                    "sex": sexo,
                    "mother_id": None,
                    "father_id": None,
                    "created_at": ahora,
                    "updated_at": ahora,
                }
            )

    try:
        if modo in ("retail", "hardware"):
            resultado = await get_db().productos.insert_many(documentos)
        elif modo == "food":
            resultado = await get_db().menu_items.insert_many(documentos)
        else:
            resultado = await get_db().livestock.insert_many(documentos)
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo guardar la ráfaga")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="No se pudieron guardar los registros. Intenta de nuevo.",
        ) from exc

    total = len(resultado.inserted_ids)
    await registrar_auditoria(
        "voice_burst_create",
        actor=usuario,
        store_id=tienda_id,
        details={"count": total, "business_mode": modo},
    )
    return VoiceAgentConfirmOut(
        saved_count=total,
        message=f"Listo: {total} registros guardados.",
    )

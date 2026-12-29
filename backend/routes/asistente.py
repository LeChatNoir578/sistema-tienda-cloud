"""Asistente de acciones por voz o texto (Groq, JSON estricto)."""

from __future__ import annotations

import json
import logging
import re
from typing import Any, Optional

import httpx
from fastapi import APIRouter, Depends, HTTPException, status

from .. import config
from ..database import get_db
from ..dependencies import get_current_tienda, get_current_user
from ..models import (
    AssistantAction,
    AssistantCommand,
    AssistantResponse,
)
from .voz import _modelo_disponible

logger = logging.getLogger("sistema_tienda.asistente")

router = APIRouter(
    prefix="/assistant",
    tags=["Asistente"],
    dependencies=[Depends(get_current_user)],
)

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
GEMINI_TIMEOUT = 10
GEMINI_GENERATE_URL = (
    "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
)
MSG_ASISTENTE_NO_DISPONIBLE = (
    "El asistente no está disponible en este momento, intenta en unos segundos"
)

TIPOS = {
    "add_to_cart",
    "remove_from_cart",
    "update_qty",
    "search_product",
    "clear_cart",
    "sort_cart",
    "update_price",
    "open_checkout",
    "create_category",
    "create_debtor",
    "create_product",
    "unknown",
}

RESPUESTA_POR_IDIOMA = {
    "en": "Done.",
    "ur": "ٹھیک ہے۔",
    "es": "Listo.",
}


def _sistema(
    productos: list[str],
    carrito: list[dict],
    modo: str,
    lang: str,
    moneda: str = "MXN ($)",
) -> str:
    lista = ", ".join(productos[:80]) if productos else "(sin productos)"
    carrito_txt = (
        ", ".join(
            f"{item.get('quantity', 1)}x {item.get('name', '')}"
            for item in carrito[:40]
        )
        or "(vacío)"
    )
    return (
        "Eres un asistente que convierte órdenes de un tendero en acciones "
        "para su punto de venta. Responde SOLO con un objeto JSON válido con "
        'las claves "reply" (texto corto de confirmación) y "actions" (lista). '
        f"El reply debe estar en el idioma '{lang}' (es=español, en=inglés, "
        "ur=urdu). Cada acción tiene: "
        '"type" (uno de add_to_cart, remove_from_cart, update_qty, '
        "search_product, clear_cart, sort_cart, update_price, open_checkout, "
        "create_category, create_debtor, create_product, "
        'unknown), "product_query" (nombre o término, o null), "quantity" '
        '(entero >= 1), "unit" ("pz" o "kg" o null), "new_price" (número o '
        'null), "sort_by" ("name", "price", "recent" o null), "category" '
        '(categoría del producto o null), "notes" (motivo del fiado o '
        'especificaciones del producto) y "requires_confirmation" (true para '
        'update_price, clear_cart, create_debtor y create_product). '
        "Reglas: usa remove_from_cart para quitar; update_qty para cambiar "
        "cantidad (con product_query si se menciona); search_product cuando "
        "quiere buscar o ver un producto; sort_cart para ordenar; "
        "open_checkout cuando pide cobrar o terminar; unknown si no se "
        "entiende (con reply corto). No inventes productos. "
        f"Modo actual: {modo}. Moneda de la tienda: {moneda}. "
        f"Productos de la tienda: {lista}. "
        f"Carrito actual: {carrito_txt}. "
        "IMPORTANTE: no verifiques si el producto existe ni respondas "
        "'producto no encontrado'; sólo clasifica la intención y copia lo "
        "que dijo el usuario en product_query. La aplicación resuelve el "
        "producto después. "
        'Ejemplo: "agrega dos sabritas" -> {"reply": "Agrego 2 Sabritas", '
        '"actions": [{"type": "add_to_cart", "product_query": "sabritas", '
        '"quantity": 2, "unit": "pz", "new_price": null, "sort_by": null, '
        '"requires_confirmation": false}]}. '
        'Si piden crear una categoría: {"type": "create_category", '
        '"product_query": "Lácteos"}. Si piden anotar un fiado: '
        '{"type": "create_debtor", "product_query": "Juan", "new_price": 50, '
        '"notes": "paga el viernes"}. Si piden crear un producto: '
        '{"type": "create_product", "product_query": "Sabritas", '
        '"category": "Botanas", "new_price": 18, "quantity": 10, '
        '"notes": "bolsa mediana"}.'
    )


async def _llamar_groq_asistente(
    texto: str, sistema: str
) -> dict:
    """Pide el JSON al modelo de chat (con reintento si el modelo cambió)."""
    headers = {"Authorization": f"Bearer {config.GROQ_API_KEY}"}
    cuerpo: dict[str, Any] = {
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
                logger.info("asistente: usando modelo %s", alterno)
                respuesta = await client.post(
                    GROQ_CHAT_URL, headers=headers, json=cuerpo
                )
    if respuesta.status_code != 200:
        logger.warning(
            "Groq asistente respondió %s: %s",
            respuesta.status_code,
            respuesta.text[:300],
        )
        if respuesta.status_code in (401, 403):
            detalle = "La clave de voz del servidor no es válida (401)."
        elif respuesta.status_code == 429:
            detalle = "El servicio está ocupado (429). Intenta en un momento."
        else:
            detalle = f"No se pudo interpretar el comando ({respuesta.status_code})."
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY, detail=detalle
        )
    contenido = respuesta.json()["choices"][0]["message"]["content"]
    return json.loads(contenido)


async def _llamar_gemini_asistente(
    texto: str, sistema: str
) -> dict:
    """Pide JSON al modelo de Gemini (REST, sin dependencias nuevas)."""
    if not config.GEMINI_API_KEY:
        raise RuntimeError("Falta GEMINI_API_KEY")
    url = GEMINI_GENERATE_URL.format(model=config.GEMINI_MODEL)
    cuerpo: dict[str, Any] = {
        "system_instruction": {"parts": [{"text": sistema}]},
        "contents": [{"role": "user", "parts": [{"text": texto}]}],
        "generationConfig": {
            "temperature": 0,
            "response_mime_type": "application/json",
        },
    }
    async with httpx.AsyncClient(timeout=GEMINI_TIMEOUT) as client:
        respuesta = await client.post(
            url,
            params={"key": config.GEMINI_API_KEY},
            json=cuerpo,
        )
    if respuesta.status_code != 200:
        raise RuntimeError(
            f"Gemini respondió {respuesta.status_code}: {respuesta.text[:200]}"
        )
    data = respuesta.json()
    texto_json = (
        data["candidates"][0]["content"]["parts"][0]["text"]
    )
    return json.loads(texto_json)


class _ProveedoresNoDisponibles(Exception):
    """Se lanzó cuando tanto Gemini como Groq fallaron."""


async def _llamar_asistente(texto: str, sistema: str) -> dict:
    """Gemini primero; si falla, Groq con la misma consulta."""
    errores: list[str] = []
    if config.GEMINI_API_KEY:
        try:
            return await _llamar_gemini_asistente(texto, sistema)
        except Exception as exc:  # noqa: BLE001
            logger.warning("Gemini no disponible: %s", exc)
            errores.append(f"Gemini: {exc}")
    if config.GROQ_API_KEY:
        try:
            return await _llamar_groq_asistente(texto, sistema)
        except Exception as exc:  # noqa: BLE001
            logger.warning("Groq no disponible: %s", exc)
            errores.append(f"Groq: {exc}")
    raise _ProveedoresNoDisponibles("; ".join(errores))


NUMEROS_TEXTO = {
    "un": 1, "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4,
    "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10,
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
    "seven": 7, "eight": 8, "nine": 9, "ten": 10,
}
RELLENO = {
    "agrega", "agregar", "anade", "añade", "suma", "pon", "quita", "quitar",
    "elimina", "borra", "busca", "buscar", "ver", "muestra", "de", "del",
    "el", "la", "los", "las", "un", "una", "unos", "unas", "al", "a", "en",
    "carrito", "cuenta", "producto", "productos", "the", "a", "an", "add",
    "remove", "delete", "search", "show", "cart", "of",
    "crea", "crear", "nuevo", "nueva", "anota", "anotar", "fiado", "deuda",
    "debe", "categoria", "category", "pesos", "peso", "rupias", "dolares",
}


def _sin_acentos(texto: str) -> str:
    reemplazos = str.maketrans(
        "áàäâãéèëêíìïîóòöôõúùüûñç",
        "aaaaaeeeeiiiiooooouuuunc",
    )
    return texto.lower().translate(reemplazos)


def _query_limpia(texto: str) -> Optional[str]:
    palabras = [
        palabra
        for palabra in texto.split()
        if palabra not in RELLENO and not palabra.isdigit()
    ]
    # Quita palabras de cantidad ("dos", "two").
    palabras = [p for p in palabras if p not in NUMEROS_TEXTO]
    consulta = " ".join(palabras).strip()
    return consulta or None


def _cantidad(texto: str) -> int:
    for palabra in texto.split():
        if palabra.isdigit():
            return max(int(palabra), 1)
        if palabra in NUMEROS_TEXTO:
            return NUMEROS_TEXTO[palabra]
    return 1


def _clasificar_simple(texto: str) -> list[AssistantAction]:
    """Respaldo por palabras clave si el modelo no identifica la acción."""
    t = _sin_acentos(texto)
    palabras = t.split()
    if ("categoria" in palabras or "category" in palabras) and (
        "producto" not in palabras
    ):
        nombre = _query_limpia(
            t.replace("categoria", " ").replace("category", " ")
        )
        if nombre:
            return [
                AssistantAction(type="create_category", product_query=nombre)
            ]
    if "fiado" in palabras or "debe" in palabras or "deuda" in palabras:
        monto = None
        for palabra in palabras:
            if palabra.isdigit():
                monto = float(palabra)
            elif palabra in NUMEROS_TEXTO:
                monto = float(NUMEROS_TEXTO[palabra])
        return [
            AssistantAction(
                type="create_debtor",
                product_query=_query_limpia(t),
                new_price=monto,
                requires_confirmation=True,
            )
        ]
    if "producto" in palabras and any(
        p in palabras for p in ("crea", "crear", "nuevo", "nueva")
    ):
        return [
            AssistantAction(
                type="create_product",
                product_query=_query_limpia(t),
                requires_confirmation=True,
            )
        ]
    if any(p in t.split() for p in ("vaciar", "vacia", "limpiar", "limpia")):
        return [AssistantAction(type="clear_cart")]
    if "ordena" in t or "ordenar" in t:
        orden = (
            "price"
            if "precio" in t
            else ("name" if "nombre" in t else None)
        )
        return [AssistantAction(type="sort_cart", sort_by=orden)]
    if any(p in t.split() for p in ("cobra", "cobrar", "terminar", "pagar")):
        return [AssistantAction(type="open_checkout")]
    if any(p in t.split() for p in ("busca", "buscar", "muestra", "ver")):
        return [
            AssistantAction(type="search_product", product_query=_query_limpia(t))
        ]
    if any(p in t.split() for p in ("quita", "quitar", "elimina", "borra")):
        return [
            AssistantAction(
                type="remove_from_cart", product_query=_query_limpia(t)
            )
        ]
    if any(
        p in t.split()
        for p in ("agrega", "agregar", "anade", "añade", "suma", "pon", "add")
    ):
        return [
            AssistantAction(
                type="add_to_cart",
                product_query=_query_limpia(t),
                quantity=_cantidad(t),
            )
        ]
    return []


_RESPUESTA_NEGATIVA = re.compile(
    r"no\s+(entiendo|entend[ií]|se\s+pudo|encontr|hay)"
    r"|i\s+(do\s+not|don'?t)\s+understand"
    r"|not\s+found|could\s+not"
    r"|سمجھا\s+نہیں|نہیں\s+ملا",
    re.IGNORECASE,
)


@router.post("/command", response_model=AssistantResponse)
async def comando_asistente(
    payload: AssistantCommand,
    tienda_id: str = Depends(get_current_tienda),
) -> AssistantResponse:
    """Clasifica la intención y devuelve acciones estructuradas.

    Usa Gemini primero y, si falla, Groq (fallback). Si ambos fallan,
    responde con un mensaje amigable sin lanzar error.
    """

    db = get_db()
    documentos = (
        await db
        .productos.find({"tienda_id": tienda_id}, {"nombre": 1})
        .sort("nombre", 1)
        .limit(80)
        .to_list(None)
    )
    productos = [str(d.get("nombre", "")) for d in documentos]
    moneda = "MXN ($)"
    try:
        from bson import ObjectId as _OID
        if _OID.is_valid(tienda_id):
            tienda = await db.negocios.find_one(
                {"_id": _OID(tienda_id)},
                {"currency_code": 1, "currency_symbol": 1},
            )
            if tienda:
                code = str(tienda.get("currency_code") or "MXN")
                sym = str(tienda.get("currency_symbol") or "$")
                moneda = f"{code} ({sym})"
    except Exception:
        pass
    lang = payload.lang if payload.lang in ("es", "en", "ur") else "es"
    sistema = _sistema(
        productos,
        payload.context.current_cart,
        payload.context.mode,
        lang,
        moneda,
    )

    try:
        datos = await _llamar_asistente(payload.text, sistema)
    except _ProveedoresNoDisponibles:
        return AssistantResponse(
            reply=MSG_ASISTENTE_NO_DISPONIBLE,
            actions=[],
        )
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo interpretar el comando: %s", exc)
        return AssistantResponse(
            reply=MSG_ASISTENTE_NO_DISPONIBLE,
            actions=[],
        )

    acciones: list[AssistantAction] = []
    for bruta in (datos.get("actions") or [])[:10]:
        if not isinstance(bruta, dict):
            continue
        tipo = str(bruta.get("type") or "unknown").strip()
        if tipo not in TIPOS:
            tipo = "unknown"

        try:
            cantidad = max(int(bruta.get("quantity") or 1), 1)
        except (TypeError, ValueError):
            cantidad = 1
        unidad = bruta.get("unit")
        if unidad not in ("pz", "kg"):
            unidad = "pz"

        precio: Optional[float] = None
        if bruta.get("new_price") is not None:
            try:
                precio = max(float(bruta["new_price"]), 0.0)
            except (TypeError, ValueError):
                precio = None

        orden = bruta.get("sort_by")
        if orden not in ("name", "price", "recent"):
            orden = None

        consulta = bruta.get("product_query")
        categoria = bruta.get("category")
        notas = bruta.get("notes")
        requiere = bool(bruta.get("requires_confirmation", False))
        if tipo in ("update_price", "clear_cart", "create_debtor", "create_product"):
            requiere = True
        if tipo == "update_price" and precio is None:
            # Sin precio no hay nada que cambiar: se pide confirmación igual.
            requiere = True

        acciones.append(
            AssistantAction(
                type=tipo,
                product_query=(
                    str(consulta).strip() if consulta else None
                ),
                quantity=cantidad,
                unit=unidad,
                new_price=precio,
                sort_by=orden,
                category=(
                    str(categoria).strip() if categoria else None
                ),
                notes=(str(notas).strip() if notas else None),
                requires_confirmation=requiere,
            )
        )

    # Si el modelo no identificó nada, se intenta una clasificación simple.
    if not acciones or all(a.type == "unknown" for a in acciones):
        alternas = _clasificar_simple(payload.text)
        if alternas:
            acciones = alternas

    respuesta = str(datos.get("reply") or "").strip()
    if acciones and all(a.type == "unknown" for a in acciones):
        respuesta = {
            "en": "I did not understand. Try: 'add two sodas' or 'sort by price'.",
            "ur": "میں سمجھا نہیں۔ مثال: 'دو کولے شامل کریں'۔",
            "es": "No entendí. Prueba: 'agrega dos sabritas' u 'ordena por precio'.",
        }.get(lang, "No entendí.")
    elif acciones and (
        not respuesta or _RESPUESTA_NEGATIVA.search(respuesta) is not None
    ):
        # La acción sí se identificó: se evita un mensaje contradictorio
        # ("No entiendo" junto a una acción válida).
        respuesta = RESPUESTA_POR_IDIOMA.get(lang, "Listo.")
    elif not respuesta:
        respuesta = RESPUESTA_POR_IDIOMA.get(lang, "Listo.")

    return AssistantResponse(reply=respuesta, actions=acciones)

"""Escáner de notas de proveedor: foto/OCR, margen y aplicación masiva."""

from __future__ import annotations

import base64
import difflib
import io
import json
import logging
import math
import re
import unicodedata
from datetime import datetime, timezone
from typing import Any, Optional

from pypdf import PdfReader

from bson import ObjectId
from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    HTTPException,
    UploadFile,
    status,
)
import httpx

from pymongo import InsertOne, UpdateOne

from .. import config
from ..auditoria import registrar_auditoria
from ..database import get_db
from ..dependencies import (
    get_current_modo,
    get_current_tienda,
    get_current_user,
    nombre_empleado,
)
from ..models import (
    CATEGORIA_GENERAL,
    InvoiceApplyOut,
    InvoiceApplyRequest,
    InvoiceParseOut,
    InvoiceParsedItemOut,
)

logger = logging.getLogger("sistema_tienda.notas_proveedor")

router = APIRouter(
    prefix="/invoices",
    tags=["Notas de proveedor"],
    dependencies=[Depends(get_current_user)],
)

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
MAX_IMAGE_BYTES = 8 * 1024 * 1024
MAX_PDF_BYTES = 5 * 1024 * 1024
TIPOS_IMAGEN = {"image/jpeg", "image/png", "image/webp"}

PROMPT_NOTA = (
    "Eres un OCR de notas de compra de proveedores. Extrae TODOS los "
    "renglones de productos de la nota. Devuelve SOLO un objeto JSON:\n"
    '{"supplier": texto o null, "items": ['
    '{"name": texto, "quantity": número, "unit_cost": número, '
    '"suggested_price": número o null}]}\n'
    "Reglas: quantity es la cantidad recibida (si no aparece usa 1); "
    "unit_cost es el costo unitario de compra; suggested_price sólo si la "
    "hoja trae un precio de venta explícito. Ignora subtotales, impuestos y "
    "totales. No inventes productos ni precios. Conserva todos los "
    "renglones aunque falte algún dato."
)


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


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


def _precio_venta(costo: float, multiplicador: float, redondear: bool) -> float:
    """Costo * margen; redondeo comercial hacia arriba a .50 / .00."""
    precio = round(max(costo, 0) * max(multiplicador, 0), 2)
    if redondear and precio > 0:
        precio = math.ceil(precio * 2) / 2
    return round(precio, 2)


def _primer_valor(datos: dict[str, Any], *claves: str) -> Any:
    for clave in claves:
        if clave in datos:
            valor = datos.get(clave)
            if valor is not None and str(valor).strip() != "":
                return valor
    return None


def _normalizar(texto: Any) -> str:
    limpio = unicodedata.normalize("NFKD", str(texto or "").casefold())
    limpio = "".join(c for c in limpio if not unicodedata.combining(c))
    limpio = re.sub(r"[^a-z0-9\s]", " ", limpio)
    return re.sub(r"\s+", " ", limpio).strip()


def _mejor_coincidencia(
    nombre: str, productos: list[dict[str, Any]]
) -> Optional[dict[str, Any]]:
    """Producto existente con nombre más parecido (o None)."""
    objetivo = _normalizar(nombre)
    if not objetivo:
        return None
    mejor: Optional[dict[str, Any]] = None
    mejor_ratio = 0.0
    tokens_objetivo = set(objetivo.split())
    for producto in productos:
        candidato = _normalizar(producto.get("nombre"))
        if not candidato:
            continue
        if candidato == objetivo:
            return producto
        ratio = difflib.SequenceMatcher(None, objetivo, candidato).ratio()
        tokens_candidato = set(candidato.split())
        if tokens_objetivo and tokens_objetivo <= tokens_candidato:
            ratio = max(ratio, 0.9)
        elif tokens_candidato and tokens_candidato <= tokens_objetivo:
            ratio = max(ratio, 0.85)
        if ratio > mejor_ratio:
            mejor_ratio = ratio
            mejor = producto
    return mejor if mejor_ratio >= 0.72 else None


def _codigo_normalizado(valor: Any) -> Optional[str]:
    limpio = re.sub(r"\s+", "", str(valor or "").strip())
    return limpio or None


def _coincide_codigo(codigo: Optional[str], producto: dict[str, Any]) -> bool:
    if not codigo:
        return False
    candidato = _codigo_normalizado(producto.get("codigo_barras"))
    if not candidato:
        return False
    if candidato == codigo:
        return True
    # Tolera ceros iniciales (equivalencia UPC-A / EAN-13).
    return candidato.lstrip("0") == codigo.lstrip("0")


def _buscar_coincidencia(
    nombre: str,
    barcode: Optional[str],
    productos: list[dict[str, Any]],
    *,
    permitir_difuso: bool = True,
) -> Optional[dict[str, Any]]:
    """Busca primero por código de barras y luego por nombre exacto."""
    for producto in productos:
        if _coincide_codigo(barcode, producto):
            return producto
    objetivo = _normalizar(nombre)
    if objetivo:
        for producto in productos:
            if _normalizar(producto.get("nombre")) == objetivo:
                return producto
    if permitir_difuso:
        return _mejor_coincidencia(nombre, productos)
    return None


def _filtro_productos(tienda_id: str, modo: str) -> dict[str, Any]:
    filtro: dict[str, Any] = {"tienda_id": tienda_id}
    if modo == "retail":
        filtro["$or"] = [
            {"modulo": "retail"},
            {"modulo": {"$exists": False}},
            {"modulo": None},
        ]
    else:
        filtro["modulo"] = modo
    return filtro


async def _productos(tienda_id: str, modo: str) -> list[dict[str, Any]]:
    return await (
        get_db()
        .productos.find(
            _filtro_productos(tienda_id, modo), {"nombre": 1, "codigo_barras": 1}
        )
        .limit(500)
        .to_list(None)
    )


async def _tienda_precios(tienda_id: str) -> tuple[float, bool]:
    tienda: dict[str, Any] = {}
    if ObjectId.is_valid(tienda_id):
        tienda = (
            await get_db().negocios.find_one(
                {"_id": ObjectId(tienda_id)},
                {"default_price_multiplier": 1, "round_sale_price": 1},
            )
            or {}
        )
    multiplicador = _numero(tienda.get("default_price_multiplier"), 1.22)
    if multiplicador <= 0:
        multiplicador = 1.22
    return multiplicador, bool(tienda.get("round_sale_price", False))


async def _groq_json(mensajes: list[dict[str, Any]], modelo: str) -> dict:
    if not config.GROQ_API_KEY:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="El escáner de notas no está configurado en el servidor.",
        )
    cuerpo = {
        "model": modelo,
        "messages": mensajes,
        "response_format": {"type": "json_object"},
        "temperature": 0,
    }
    try:
        async with httpx.AsyncClient(timeout=60) as client:
            respuesta = await client.post(
                GROQ_CHAT_URL,
                headers={"Authorization": f"Bearer {config.GROQ_API_KEY}"},
                json=cuerpo,
            )
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="La lectura de la nota tardó demasiado. Intenta de nuevo.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("No se pudo llamar a Groq para la nota")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo leer la nota. Intenta de nuevo.",
        ) from exc

    if respuesta.status_code != 200:
        logger.warning(
            "Groq nota respondió %s: %s",
            respuesta.status_code,
            respuesta.text[:300],
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"No se pudo leer la nota ({respuesta.status_code}).",
        )
    try:
        contenido = respuesta.json()["choices"][0]["message"]["content"]
        datos = json.loads(contenido)
        return datos if isinstance(datos, dict) else {}
    except Exception as exc:  # noqa: BLE001
        logger.exception("Respuesta inválida de Groq para la nota")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="No se pudo entender la nota. Intenta de nuevo.",
        ) from exc


async def _armar_lectura(
    datos: dict[str, Any], tienda_id: str, modo: str
) -> InvoiceParseOut:
    multiplicador, redondear = await _tienda_precios(tienda_id)
    productos = await _productos(tienda_id, modo)
    importado = bool(datos.get("_importado"))

    items: list[InvoiceParsedItemOut] = []
    brutos = datos.get("items") or datos.get("productos") or []
    for bruto in brutos[:100]:
        if not isinstance(bruto, dict):
            continue
        nombre = " ".join(
            str(_primer_valor(bruto, "name", "nombre") or "").split()
        )
        if not nombre:
            continue
        cantidad = max(
            0.0,
            _numero(_primer_valor(bruto, "quantity", "cantidad"), 1),
        )
        costo = max(
            0.0,
            _numero(
                _primer_valor(bruto, "unit_cost", "precio_compra"), 0
            ),
        )
        sugerido = _numero_opcional(
            _primer_valor(bruto, "suggested_price", "precio_venta")
        )
        barcode = _codigo_normalizado(
            _primer_valor(bruto, "barcode", "codigo_barras")
        )
        categoria = str(
            _primer_valor(bruto, "category", "categoria") or ""
        ).strip() or None
        venta = _precio_venta(costo, multiplicador, redondear)
        # La nota nativa trae precio_venta explícito: se respeta en el preview.
        if "precio_venta" in bruto or "sale_price" in bruto:
            precio_explicito = _numero_opcional(
                _primer_valor(bruto, "precio_venta", "sale_price")
            )
            if precio_explicito is not None and precio_explicito > 0:
                venta = round(precio_explicito, 2)
        coincidencia = _buscar_coincidencia(
            nombre,
            barcode,
            productos,
            permitir_difuso=not importado,
        )
        items.append(
            InvoiceParsedItemOut(
                name=nombre,
                quantity=cantidad,
                unit_cost=costo,
                suggested_price=sugerido,
                sale_price=venta,
                barcode=barcode,
                category=categoria,
                matched_product_id=(
                    str(coincidencia["_id"]) if coincidencia else None
                ),
                matched_product_name=(
                    str(coincidencia.get("nombre")) if coincidencia else None
                ),
                action="update" if coincidencia else "create",
            )
        )

    return InvoiceParseOut(
        supplier=(
            str(
                datos.get("supplier")
                or datos.get("proveedor")
                or ""
            ).strip()
            or None
        ),
        multiplier=multiplicador,
        round_sale_price=redondear,
        items=items,
    )


async def _interpretarTexto(
    texto: str, tienda_id: str, modo: str
) -> InvoiceParseOut:
    """Envia el texto a Groq con el mismo prompt que el OCR de foto."""
    mensajes = [
        {"role": "system", "content": PROMPT_NOTA},
        {"role": "user", "content": texto.strip()[:8000]},
    ]
    datos = await _groq_json(mensajes, config.GROQ_CHAT_MODEL)
    return await _armar_lectura(datos, tienda_id, modo)


@router.post("/parse-photo", response_model=InvoiceParseOut)
async def parsear_nota(
    file: Optional[UploadFile] = File(default=None),
    text: Optional[str] = Form(default=None),
    items_json: Optional[str] = Form(default=None),
    supplier: Optional[str] = Form(default=None),
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> InvoiceParseOut:
    """Lee una foto/texto o importa ítems ya estructurados y sugiere precios."""
    datos: dict[str, Any]
    if (items_json or "").strip():
        if len(items_json) > 500_000:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="La nota importada es demasiado grande.",
            )
        try:
            importados = json.loads(items_json)
        except (TypeError, ValueError) as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="El archivo MaLife no tiene un JSON válido.",
            ) from exc
        if not isinstance(importados, list):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="El archivo MaLife debe traer una lista de productos.",
            )
        datos = {
            "supplier": supplier,
            "items": [x for x in importados if isinstance(x, dict)],
            "_importado": True,
        }
    else:
        contenido = b""
        tipo = "image/jpeg"
        if file is not None:
            contenido = await file.read()
            tipo = (file.content_type or "image/jpeg").lower()
            if not contenido:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="La imagen llegó vacía.",
                )
            if len(contenido) > MAX_IMAGE_BYTES:
                raise HTTPException(
                    status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                    detail="La imagen es demasiado grande (máximo 8 MB).",
                )
            if tipo not in TIPOS_IMAGEN:
                raise HTTPException(
                    status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
                    detail=(
                        "Formato de imagen no soportado "
                        "(usa JPG, PNG o WEBP)."
                    ),
                )
        elif not (text or "").strip():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Envía una foto o el texto de la nota.",
            )

        if contenido:
            data_url = (
                f"data:{tipo};base64,{base64.b64encode(contenido).decode()}"
            )
            mensajes = [
                {
                    "role": "user",
                    "content": [
                        {"type": "text", "text": PROMPT_NOTA},
                        {
                            "type": "image_url",
                            "image_url": {"url": data_url},
                        },
                    ],
                }
            ]
            modelo = config.GROQ_VISION_MODEL
        else:
            # Texto (p. ej. el texto extraído de un PDF): mismo pipeline
            # de Groq que el OCR de foto.
            return await _interpretarTexto(
                (text or "").strip()[:8000], tienda_id, modo
            )

        datos = await _groq_json(mensajes, modelo)
    return await _armar_lectura(datos, tienda_id, modo)





MENSAJA_PDF_SIN_TEXTO = (
    "El PDF no tiene texto extraíble. Sube la nota como foto en "
    "'Escanear nota (foto)' o conviértela a imagen."
)


async def _extraer_texto_pdf(contenido: bytes) -> str:
    """Extrae el texto de todas las páginas con pypdf."""
    reader = PdfReader(io.BytesIO(contenido))
    partes: list[str] = []
    for pagina in reader.pages:
        try:
            texto = pagina.extract_text()
        except Exception:
            texto = None
        if texto:
            partes.append(texto)
    return "\n".join(partes)


def _es_nota_malife(texto: str) -> bool:
    """Detecta el formato de tabla que generan las notas MaLife."""
    lineas = [linea.strip() for linea in texto.splitlines() if linea.strip()]
    return any(
        "Cantidad" in linea and "Producto" in linea and "Subtotal" in linea
        for linea in lineas
    )


def _extraer_supplier_malife(texto: str) -> Optional[str]:
    for linea in texto.splitlines():
        coincidencia = re.search(r"Nombre del Proveedor:\s*(.+)", linea)
        if coincidencia:
            return " ".join(coincidencia.group(1).split())
    return None


def _extraer_items_malife(texto: str) -> list[dict[str, Any]]:
    """Extrae los renglones de una nota MaLife generada por la app.

    Formato de fila: <cantidad> <producto> $unitario $sugerido $subtotal
    (o sin sugerido: -).
    """
    items: list[dict[str, Any]] = []
    lineas = [linea.strip() for linea in texto.splitlines() if linea.strip()]
    indice = None
    for i, linea in enumerate(lineas):
        if "Cantidad" in linea and "Producto" in linea and "Subtotal" in linea:
            indice = i
            break
    if indice is None:
        return items
    for linea in lineas[indice + 1 :]:
        partes = linea.split()
        cantidad = 1.0
        inicio = 0
        if partes and re.fullmatch(r"\d+", partes[0]):
            cantidad = float(partes[0])
            inicio = 1
        nombres: list[str] = []
        dinero: list[float] = []
        for parte in partes[inicio:]:
            if parte.startswith("$"):
                dinero.append(float(_numero(parte.replace("$", ""), 0.0)))
            elif parte != "-":
                nombres.append(parte)
        nombre = " ".join(nombres).strip()
        if not nombre or len(dinero) < 2:
            continue
        items.append(
            {
                "name": nombre,
                "quantity": cantidad,
                "unit_cost": dinero[0],
                "suggested_price": dinero[1] if len(dinero) >= 3 else None,
                "precio_venta": dinero[1] if len(dinero) >= 3 else None,
                "subtotal": dinero[-1],
            }
        )
    return items


@router.post("/parse-pdf", response_model=InvoiceParseOut)
async def parsear_nota_pdf(
    file: UploadFile = File(...),
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> InvoiceParseOut:
    """Lee el texto de un PDF y lo interpreta como una nota (Groq/OCR)."""
    contenido = await file.read()
    nombre = (file.filename or "").lower()
    if not (
        nombre.endswith(".pdf") or (file.content_type or "") == "application/pdf"
    ):
        raise HTTPException(415, "El archivo debe ser un PDF (.pdf).")
    if len(contenido) > MAX_PDF_BYTES:
        raise HTTPException(413, "El PDF es demasiado grande (máximo 5 MB).")
    if not contenido:
        raise HTTPException(400, "El PDF llegó vacío.")
    try:
        texto = await _extraer_texto_pdf(contenido)
    except Exception:
        raise HTTPException(422, "El archivo no es un PDF válido.")
    if not texto.strip():
        raise HTTPException(422, MENSAJA_PDF_SIN_TEXTO)
    if _es_nota_malife(texto):
        # PDF generado por MaLife: extrae la tabla sin pasar por Groq.
        datos = {
            "supplier": _extraer_supplier_malife(texto),
            "items": _extraer_items_malife(texto),
        }
        return await _armar_lectura(datos, tienda_id, modo)
    # PDF con texto libre: mismo pipeline de Groq que el OCR de foto.
    return await _interpretarTexto(texto.strip()[:8000], tienda_id, modo)


async def _buscar_producto_aplicar(
    db: Any, tienda_id: str, item: Any
) -> Optional[dict[str, Any]]:
    """Localiza el producto a actualizar por id, código de barras o nombre."""
    if item.matched_product_id and ObjectId.is_valid(item.matched_product_id):
        actual = await db.productos.find_one(
            {
                "_id": ObjectId(item.matched_product_id),
                "tienda_id": tienda_id,
            }
        )
        if actual is not None:
            return actual
    codigo = _codigo_normalizado(item.barcode)
    if codigo:
        variantes = list(
            dict.fromkeys([str(item.barcode or "").strip(), codigo])
        )
        for valor in variantes:
            if not valor:
                continue
            actual = await db.productos.find_one(
                {"tienda_id": tienda_id, "codigo_barras": valor}
            )
            if actual is not None:
                return actual
    nombre = " ".join(item.name.split())
    if not nombre:
        return None
    actual = await db.productos.find_one(
        {"tienda_id": tienda_id, "nombre": nombre}
    )
    if actual is not None:
        return actual
    return await db.productos.find_one(
        {
            "tienda_id": tienda_id,
            "nombre": {
                "$regex": "^" + re.escape(nombre) + "$",
                "$options": "i",
            },
        }
    )


@router.post("/apply", response_model=InvoiceApplyOut)
async def aplicar_nota(
    payload: InvoiceApplyRequest,
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
    usuario: dict = Depends(get_current_user),
) -> InvoiceApplyOut:
    """Actualiza stock/precios y crea nuevos en un solo ``bulk_write``."""
    db = get_db()
    ahora = _ahora()
    operaciones: list[Any] = []
    creados = 0
    actualizados = 0

    for item in payload.items:
        nombre = " ".join(item.name.split())
        if not nombre:
            continue
        cantidad = max(0, int(round(item.quantity)))
        precio_nuevo = round(item.sale_price, 2)
        codigo = str(item.barcode or "").strip() or None
        categoria = (
            " ".join(str(item.category or "").split())
            or (
                "Ferretería"
                if modo == "hardware"
                else CATEGORIA_GENERAL
            )
        )

        actual = await _buscar_producto_aplicar(db, tienda_id, item)
        if actual is not None:
            modulo = actual.get("modulo")
            compatible = (
                modulo in (None, "retail")
                if modo == "retail"
                else modulo == modo
            )
            if compatible:
                cambios: dict[str, Any] = {"actualizado_en": ahora}
                precio_actual = round(
                    float(actual.get("precio_venta") or 0), 2
                )
                # Solo cambia el precio si la nota trae uno válido y distinto.
                if (
                    precio_nuevo > 0
                    and abs(precio_nuevo - precio_actual) >= 0.005
                ):
                    cambios["precio_venta"] = precio_nuevo
                    cambios["needs_completion"] = False
                if codigo and not str(
                    actual.get("codigo_barras") or ""
                ).strip():
                    cambios["codigo_barras"] = codigo
                if categoria and not str(
                    actual.get("categoria") or ""
                ).strip():
                    cambios["categoria"] = categoria
                operacion: dict[str, Any] = {
                    "$inc": {"cantidad": cantidad}
                }
                if cambios:
                    operacion["$set"] = cambios
                operaciones.append(
                    UpdateOne(
                        {"_id": actual["_id"], "tienda_id": tienda_id},
                        operacion,
                    )
                )
                actualizados += 1
                continue

        documento = {
            "tienda_id": tienda_id,
            "store_id": tienda_id,
            "business_mode": modo,
            "nombre": nombre,
            "codigo_barras": codigo,
            "cantidad": cantidad,
            "precio_venta": precio_nuevo,
            "categoria": categoria,
            "especificaciones": None,
            "needs_completion": precio_nuevo <= 0,
            "is_free_item": False,
            "client_tx_id": None,
            "modulo": modo,
            "sku": None,
            "brand": None,
            "size_spec": None,
            "location": None,
            "shelf_id": None,
            "unit_type": "pza",
            "bulk_pack_size": None,
            "supplier": payload.supplier,
            "min_stock": None,
            "busqueda": " ".join(
                parte for parte in (nombre, codigo or "", categoria) if parte
            )
            .strip()
            .lower(),
            "actualizado_en": ahora,
        }
        operaciones.append(InsertOne(documento))
        creados += 1

    if operaciones:
        await db.productos.bulk_write(operaciones, ordered=False)

    total = round(
        sum(i.unit_cost * i.quantity for i in payload.items), 2
    )
    factura = {
        "store_id": tienda_id,
        "tienda_id": tienda_id,
        "business_mode": modo,
        "supplier": payload.supplier,
        "total": total,
        "products_count": len(payload.items),
        "created_count": creados,
        "updated_count": actualizados,
        "created_at": ahora,
        "created_by": nombre_empleado(usuario),
    }
    resultado = await db.supplier_invoices.insert_one(factura)
    await registrar_auditoria(
        "supplier_invoice_applied",
        actor=usuario,
        store_id=tienda_id,
        details={
            "products": len(payload.items),
            "created": creados,
            "updated": actualizados,
            "total": total,
        },
    )

    guardados = creados + actualizados
    return InvoiceApplyOut(
        saved_count=guardados,
        created_count=creados,
        updated_count=actualizados,
        invoice_id=str(resultado.inserted_id),
        message=(
            f"Listo: {guardados} registros guardados "
            f"({actualizados} actualizados, {creados} nuevos)."
        ),
    )

"""Rutas de inventario: productos y movimientos de stock."""

from __future__ import annotations

import logging
import re
from datetime import datetime, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument
from pymongo.errors import DuplicateKeyError

from ..auditoria import registrar_auditoria
from ..barcodes import get_barcode
from ..database import get_db
from ..ferreteria_service import filtro_anaqueles
from ..idempotencia import duplicado, recordar, respuesta_previa
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    object_id_or_400,
    require_owner,
)
from ..models import (
    AjusteStock,
    CATEGORIA_GENERAL,
    MensajeOut,
    ProductoCreate,
    ProductoExpressOut,
    ProductoExpressRequest,
    ProductoOut,
    ProductoUpdate,
)
from ..serializers import doc_to_api

logger = logging.getLogger("sistema_tienda.productos")

# Rutas sin prefijo: se montan dos veces para ofrecer /productos (canónico)
# y /products (alias en inglés) sin duplicar la lógica.
_rutas = APIRouter(
    tags=["Productos"],
    dependencies=[Depends(get_current_user)],
)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _texto_busqueda(
    nombre: str,
    barcode: Optional[str],
    categoria: str,
    especificaciones: Any = None,
) -> str:
    """Campo desnormalizado para buscar también dentro de las especificaciones."""
    partes: list[str] = [nombre, barcode or "", categoria]
    if isinstance(especificaciones, dict):
        for clave, valor in especificaciones.items():
            partes.extend([str(clave), str(valor)])
    elif especificaciones:
        partes.append(str(especificaciones))
    return " ".join(parte for parte in partes if parte).strip().lower()


def _variantes_codigo(codigo: str) -> list[str]:
    """Normaliza espacios y ceros iniciales; equivalencia UPC-A/EAN-13."""
    s = re.sub(r"\s+", "", (codigo or "").strip())
    if not s:
        return []
    variantes: list[str] = [s]

    def _add(valor: str) -> None:
        if valor and valor not in variantes:
            variantes.append(valor)

    if s.isdigit():
        sin_ceros = s.lstrip("0")
        base = sin_ceros or "0"
        _add(base)
        if len(s) == 12:
            _add("0" + s)  # UPC-A -> EAN-13
        if len(s) == 13 and s.startswith("0"):
            _add(s[1:])  # EAN-13 -> UPC-A
        if len(base) == 12:
            _add("0" + base)
        if len(base) == 13 and base.startswith("0"):
            _add(base[1:])
    return variantes


async def _buscar_por_codigo(
    codigo: str, tienda_id: str
) -> Optional[dict[str, Any]]:
    """Busca un producto por código; tolera espacios, ceros y mayúsculas."""
    productos = get_db().productos
    for variante in _variantes_codigo(codigo):
        documento = await productos.find_one(
            {"tienda_id": tienda_id, "barcode": variante}
        )
        if documento is not None:
            return documento
        # Tolerancia a lectores que cambian mayúsculas/minúsculas (Code 39/128).
        patron = "^" + re.escape(variante) + "$"
        documento = await productos.find_one(
            {
                "tienda_id": tienda_id,
                "barcode": {"$regex": patron, "$options": "i"},
            }
        )
        if documento is not None:
            return documento
    return None


async def _registrar_movimiento(
    producto_id: str,
    nombre_producto: str,
    tipo: str,
    cantidad: int,
    tienda_id: str,
) -> None:
    """Agrega un registro al historial de movimientos de inventario."""
    try:
        await get_db().movimientos_inventario.insert_one(
            {
                "tienda_id": tienda_id,
                "producto_id": producto_id,
                "nombre_producto": nombre_producto,
                "tipo": tipo,
                "cantidad": cantidad,
                "fecha": _now(),
            }
        )
    except Exception:  # noqa: BLE001 - el historial no debe tumbar la operación
        logger.exception("No se pudo registrar el movimiento de inventario")


async def _incrementar_existente(
    productos: Any,
    existente: dict[str, Any],
    tienda_id: str,
    ahora: datetime,
    nombre_alternativo: str,
) -> Optional[dict[str, Any]]:
    """Suma ``+1`` a las existencias de un producto ya registrado."""
    actualizado = await productos.find_one_and_update(
        {"_id": existente["_id"], "tienda_id": tienda_id},
        {"$inc": {"cantidad": 1}, "$set": {"actualizado_en": ahora}},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is not None:
        await _registrar_movimiento(
            producto_id=str(actualizado["_id"]),
            nombre_producto=actualizado.get("nombre", nombre_alternativo),
            tipo="entrada",
            cantidad=1,
            tienda_id=tienda_id,
        )
    return actualizado


async def _validar_anaquel(
    valor: Optional[str], tienda_id: str
) -> Optional[str]:
    """Devuelve el id del anaquel si existe en la tienda, o lanza error."""
    limpio = str(valor or "").strip()
    if not limpio:
        return None
    if not ObjectId.is_valid(limpio):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El anaquel indicado no es válido.",
        )
    existe = await get_db().hardware_shelves.find_one(
        filtro_anaqueles(tienda_id, {"_id": ObjectId(limpio)}), {"_id": 1}
    )
    if existe is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Anaquel no encontrado.",
        )
    return limpio


@_rutas.get("", response_model=list[ProductoOut])
async def listar_productos(
    q: Optional[str] = Query(
        default=None,
        max_length=120,
        description="Búsqueda en nombre, código de barras y especificaciones",
    ),
    pending_only: bool = Query(
        default=False,
        description="Solo productos sin precio o marcados como pendientes",
    ),
    libres: bool = Query(
        default=False,
        description="Solo productos libres / a granel (sin código de barras)",
    ),
    category: Optional[str] = Query(
        default=None, max_length=80, description="Filtrar por categoría"
    ),
    modulo: Optional[str] = Query(
        default=None,
        max_length=20,
        description=(
            "Inventario por módulo: retail (incluye los antiguos sin etiqueta), "
            "food, livestock o hardware"
        ),
    ),
    shelf_id: Optional[str] = Query(
        default=None,
        max_length=60,
        description="Filtrar por anaquel de ferretería (hardware-shelves)",
    ),
    limit: Optional[int] = Query(
        default=None,
        ge=0,
        le=500,
        description=(
            "Máximo de resultados. Sin filtros se aplica 50 por defecto; "
            "0 devuelve todos."
        ),
    ),
    skip: int = Query(default=0, ge=0),
    tienda_id: str = Depends(get_current_tienda),
) -> list[ProductoOut]:
    """Lista los productos del negocio, con búsqueda, filtros y paginación."""
    productos = get_db().productos
    termino = (q or "").strip()
    condiciones: list[dict[str, Any]] = [{"tienda_id": tienda_id}]

    if pending_only:
        condiciones.append(
            {
                "$or": [
                    {"precio_venta": {"$lte": 0}},
                    {"needs_completion": True},
                ]
            }
        )

    if libres:
        condiciones.append({"is_free_item": True})

    # "Todas"/"Todas las categorías"/vacío no filtran; el resto es exacto
    # e insensible a mayúsculas y espacios.
    categoria_filtro = (category or "").strip()
    if categoria_filtro.casefold() in {
        "",
        "todas",
        "todas las categorias",
        "todas las categorías",
    }:
        categoria_filtro = ""

    if modulo and modulo.strip():
        elegido = modulo.strip()
        if elegido == "retail":
            # Los productos antiguos sin etiqueta siguen siendo de Mi Tienda.
            condiciones.append(
                {
                    "$or": [
                        {"modulo": "retail"},
                        {"modulo": {"$exists": False}},
                        {"modulo": None},
                    ]
                }
            )
        else:
            condiciones.append({"modulo": elegido})

    anaquel_filtro = (shelf_id or "").strip()
    if anaquel_filtro.casefold() in {"unassigned", "sin_asignar", "sin-anaquel"}:
        condiciones.append(
            {
                "$or": [
                    {"shelf_id": None},
                    {"shelf_id": {"$exists": False}},
                    {"shelf_id": ""},
                ]
            }
        )
    elif anaquel_filtro:
        condiciones.append({"shelf_id": anaquel_filtro})

    if categoria_filtro:
        condiciones.append(
            {
                "categoria": {
                    "$regex": "^" + re.escape(categoria_filtro) + "$",
                    "$options": "i",
                }
            }
        )

    if termino:
        patron = re.escape(termino)
        condiciones.append(
            {
                "$or": [
                    {"nombre": {"$regex": patron, "$options": "i"}},
                    {"barcode": {"$regex": patron, "$options": "i"}},
                    {"busqueda": {"$regex": patron, "$options": "i"}},
                    {"especificaciones": {"$regex": patron, "$options": "i"}},
                    {"categoria": {"$regex": patron, "$options": "i"}},
                ]
            }
        )

    filtro: dict[str, Any] = (
        condiciones[0] if len(condiciones) == 1 else {"$and": condiciones}
    )

    # Paginación: con filtros se devuelve todo salvo que el cliente pida un
    # límite; sin filtros se limita a 50 para no saturar el celular.
    hay_filtros = bool(
        termino
        or pending_only
        or libres
        or categoria_filtro
        or modulo
        or anaquel_filtro
    )
    efectivo = limit
    if efectivo is None:
        efectivo = 0 if hay_filtros else 50

    # Proyección ligera: se omiten campos internos que la API no expone.
    # Orden estable (nombre + _id): editar un producto no lo reordena ni
    # mueve la lista bajo el scroll del usuario.
    cursor = (
        productos.find(filtro, {"busqueda": 0, "tienda_id": 0})
        .sort([("nombre", 1), ("_id", 1)])
        .skip(skip)
    )
    if efectivo and efectivo > 0:
        cursor = cursor.limit(efectivo)
    documentos = await cursor.to_list(None)
    return [ProductoOut(**doc_to_api(doc)) for doc in documentos]


@_rutas.post(
    "/express",
    response_model=ProductoExpressOut,
    status_code=status.HTTP_201_CREATED,
)
async def alta_express(
    payload: ProductoExpressRequest,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoExpressOut:
    """Alta rápida con escáner: solo código de barras y nombre.

    Si el código ya existe suma ``+1`` a las existencias y devuelve
    ``action: "incremented"``. Si es nuevo lo crea sin precio y devuelve
    ``action: "created"`` para completarlo después desde Inventario.
    """
    productos = get_db().productos
    ahora = _now()

    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await productos.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(
                ProductoExpressOut(
                    **doc_to_api(doc), action="incremented", duplicate=True
                )
            )

    existente = await _buscar_por_codigo(payload.barcode, tienda_id)
    if existente is not None:
        actualizado = await _incrementar_existente(
            productos, existente, tienda_id, ahora, payload.nombre
        )
        if actualizado is not None:
            await recordar(
                tienda_id,
                payload.client_tx_id,
                "create_product_express",
                coleccion="productos",
                doc_id=actualizado["_id"],
            )
            return ProductoExpressOut(
                **doc_to_api(actualizado), action="incremented"
            )

    categoria = (payload.categoria or "").strip() or CATEGORIA_GENERAL
    especificaciones = (payload.especificaciones or "").strip()
    documento = {
        "tienda_id": tienda_id,
        "nombre": payload.nombre,
        "barcode": payload.barcode,
        "cantidad": 1,
        "precio_venta": 0.0,
        "categoria": categoria,
        "especificaciones": especificaciones,
        "needs_completion": True,
        "busqueda": _texto_busqueda(
            payload.nombre, payload.barcode, categoria, especificaciones
        ),
        "client_tx_id": payload.client_tx_id,
        "modulo": payload.modulo,
        "actualizado_en": ahora,
    }

    try:
        resultado = await productos.insert_one(documento)
    except DuplicateKeyError:
        # Otra lectura ganó la carrera: se comporta como código existente.
        existente = await _buscar_por_codigo(payload.barcode, tienda_id)
        if existente is None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Ya existe un producto con ese código de barras",
            ) from None
        actualizado = await _incrementar_existente(
            productos, existente, tienda_id, ahora, payload.nombre
        )
        if actualizado is None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Ya existe un producto con ese código de barras",
            )
        return ProductoExpressOut(
            **doc_to_api(actualizado), action="incremented"
        )

    documento["_id"] = resultado.inserted_id
    await _registrar_movimiento(
        producto_id=str(resultado.inserted_id),
        nombre_producto=payload.nombre,
        tipo="entrada",
        cantidad=1,
        tienda_id=tienda_id,
    )
    await recordar(
        tienda_id,
        payload.client_tx_id,
        "create_product_express",
        coleccion="productos",
        doc_id=resultado.inserted_id,
    )
    return ProductoExpressOut(**doc_to_api(documento), action="created")


@_rutas.get("/codigo/{codigo:path}", response_model=ProductoOut)
@_rutas.get("/barcode/{codigo:path}", response_model=ProductoOut)
async def obtener_producto_por_codigo(
    codigo: str,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Busca un producto por su código de barras exacto.

    Se usa desde la consulta rápida de precio del Dashboard. Si el código no
    existe se responde 404 para que el frontend ofrezca darlo de alta con ese
    mismo código ya prellenado.
    """
    limpio = codigo.strip()
    if not limpio:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El código de barras no puede estar vacío",
        )

    documento = await _buscar_por_codigo(limpio, tienda_id)
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Producto no registrado para el código {limpio}",
        )
    return ProductoOut(**doc_to_api(documento))


@_rutas.get("/{producto_id}", response_model=ProductoOut)
async def obtener_producto(
    producto_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Obtiene un producto puntual por su identificador."""
    oid = object_id_or_400(producto_id)
    documento = await get_db().productos.find_one(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Producto no encontrado",
        )
    return ProductoOut(**doc_to_api(documento))


@_rutas.post("", response_model=ProductoOut, status_code=status.HTTP_201_CREATED)
async def crear_producto(
    payload: ProductoCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Crea un producto y registra la entrada inicial de inventario."""
    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await get_db().productos.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(ProductoOut(**doc_to_api(doc), duplicate=True))

    ahora = _now()
    precio = round(float(payload.precio_venta), 2)
    shelf_id = await _validar_anaquel(payload.shelf_id, tienda_id)
    documento = {
        "tienda_id": tienda_id,
        "nombre": payload.nombre,
        "barcode": payload.barcode,
        "cantidad": payload.cantidad,
        "precio_venta": precio,
        "categoria": payload.categoria,
        "especificaciones": payload.especificaciones,
        "needs_completion": (precio <= 0) and not payload.is_free_item,
        "is_free_item": payload.is_free_item,
        "client_tx_id": payload.client_tx_id,
        "modulo": payload.modulo,
        # Ferretería (opcionales).
        "sku": payload.sku,
        "brand": payload.brand,
        "size_spec": payload.size_spec,
        "location": payload.location,
        "shelf_id": shelf_id,
        "unit_type": payload.unit_type,
        "bulk_pack_size": payload.bulk_pack_size,
        "supplier": payload.supplier,
        "min_stock": payload.min_stock,
        "busqueda": _texto_busqueda(
            payload.nombre,
            payload.barcode,
            payload.categoria,
            payload.especificaciones,
        ),
        "actualizado_en": ahora,
    }

    try:
        resultado = await get_db().productos.insert_one(documento)
    except DuplicateKeyError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un producto con ese código de barras",
        ) from exc

    documento["_id"] = resultado.inserted_id
    if payload.cantidad > 0:
        await _registrar_movimiento(
            producto_id=str(resultado.inserted_id),
            nombre_producto=payload.nombre,
            tipo="entrada",
            cantidad=payload.cantidad,
            tienda_id=tienda_id,
        )

    await recordar(
        tienda_id,
        payload.client_tx_id,
        "create_product",
        coleccion="productos",
        doc_id=resultado.inserted_id,
    )
    return ProductoOut(**doc_to_api(documento))


@_rutas.put("/{producto_id}", response_model=ProductoOut)
@_rutas.patch("/{producto_id}", response_model=ProductoOut)
async def actualizar_producto(
    producto_id: str,
    payload: ProductoUpdate,
    tienda_id: str = Depends(get_current_tienda),
    usuario: dict = Depends(get_current_user),
) -> ProductoOut:
    """Edición completa: nombre, código, precio, existencias y especificaciones.

    ``needs_completion`` se apaga sola cuando el precio queda en ``> 0`` y se
    vuelve a encender si el precio se deja en ``0``.
    """
    oid = object_id_or_400(producto_id)
    productos = get_db().productos
    actual = await productos.find_one({"_id": oid, "tienda_id": tienda_id})
    if actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Producto no encontrado",
        )

    campos = payload.model_fields_set
    cambios: dict[str, Any] = {}

    if "nombre" in campos and payload.nombre is not None:
        cambios["nombre"] = payload.nombre
    # Nunca se borra el código por omisión: sólo un valor no vacío lo
    # reemplaza. Enviar null/"" se ignora para no perder el código existente.
    if "barcode" in campos and payload.barcode:
        nuevo_codigo = payload.barcode
        if nuevo_codigo != get_barcode(actual):
            duplicado = await productos.find_one(
                {
                    "tienda_id": tienda_id,
                    "barcode": nuevo_codigo,
                    "_id": {"$ne": oid},
                },
                {"_id": 1, "nombre": 1},
            )
            if duplicado is not None:
                nombre_dup = str(duplicado.get("nombre") or "otro producto").strip()
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail=f"El código ya está registrado en: {nombre_dup}.",
                )
        cambios["barcode"] = nuevo_codigo
    es_libre = bool(
        cambios.get("is_free_item", actual.get("is_free_item", False))
    )
    if "precio_venta" in campos and payload.precio_venta is not None:
        cambios["precio_venta"] = round(float(payload.precio_venta), 2)
        cambios["needs_completion"] = (
            cambios["precio_venta"] <= 0 and not es_libre
        )
    if "cantidad" in campos and payload.cantidad is not None:
        cambios["cantidad"] = int(payload.cantidad)
    if "especificaciones" in campos:
        cambios["especificaciones"] = payload.especificaciones
    if "categoria" in campos and payload.categoria is not None:
        cambios["categoria"] = payload.categoria.strip() or CATEGORIA_GENERAL
    if "is_free_item" in campos and payload.is_free_item is not None:
        cambios["is_free_item"] = payload.is_free_item
    if "modulo" in campos:
        cambios["modulo"] = payload.modulo
    if "shelf_id" in campos:
        cambios["shelf_id"] = await _validar_anaquel(
            payload.shelf_id, tienda_id
        )
    for campo_hw in (
        "sku",
        "brand",
        "size_spec",
        "location",
        "unit_type",
        "bulk_pack_size",
        "supplier",
        "min_stock",
    ):
        if campo_hw in campos:
            cambios[campo_hw] = getattr(payload, campo_hw)

    if not cambios:
        return ProductoOut(**doc_to_api(actual))

    nombre = cambios.get("nombre", actual.get("nombre", ""))
    codigo = cambios.get("barcode", get_barcode(actual))
    categoria = cambios.get("categoria", actual.get("categoria", CATEGORIA_GENERAL))
    especificaciones = cambios.get(
        "especificaciones", actual.get("especificaciones")
    )
    cambios["busqueda"] = _texto_busqueda(
        nombre, codigo, categoria, especificaciones
    )
    cambios["actualizado_en"] = _now()

    try:
        actualizado = await productos.find_one_and_update(
            {"_id": oid, "tienda_id": tienda_id},
            {"$set": cambios},
            return_document=ReturnDocument.AFTER,
        )
    except DuplicateKeyError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe otro producto con ese código de barras",
        ) from exc

    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Producto no encontrado",
        )

    precio_anterior = float(actual.get("precio_venta", 0) or 0)
    precio_nuevo = float(actualizado.get("precio_venta", 0) or 0)
    if abs(precio_anterior - precio_nuevo) > 0.0001:
        await registrar_auditoria(
            "update_price",
            actor=usuario,
            store_id=tienda_id,
            details={
                "producto": actualizado.get("nombre"),
                "producto_id": str(oid),
                "precio_anterior": precio_anterior,
                "precio_nuevo": precio_nuevo,
            },
        )

    cantidad_anterior = int(actual.get("cantidad", 0))
    cantidad_nueva = int(actualizado.get("cantidad", 0))
    if cantidad_nueva != cantidad_anterior:
        await _registrar_movimiento(
            producto_id=str(oid),
            nombre_producto=actualizado.get("nombre", nombre),
            tipo="entrada" if cantidad_nueva > cantidad_anterior else "salida",
            cantidad=abs(cantidad_nueva - cantidad_anterior),
            tienda_id=tienda_id,
        )

    return ProductoOut(**doc_to_api(actualizado))


@_rutas.patch("/{producto_id}/ajustar", response_model=ProductoOut)
async def ajustar_stock(
    producto_id: str,
    payload: AjusteStock,
    tienda_id: str = Depends(get_current_tienda),
) -> ProductoOut:
    """Suma o resta stock de forma atómica con ``$inc``, sin bajar de cero."""
    oid = object_id_or_400(producto_id)
    productos = get_db().productos
    delta = payload.delta

    filtro: dict[str, Any] = {"_id": oid, "tienda_id": tienda_id}
    if delta < 0:
        filtro["cantidad"] = {"$gte": abs(delta)}

    actualizado = await productos.find_one_and_update(
        filtro,
        {
            "$inc": {"cantidad": delta},
            "$set": {"actualizado_en": _now()},
        },
        return_document=ReturnDocument.AFTER,
    )

    if actualizado is None:
        existe = await productos.find_one(
            {"_id": oid, "tienda_id": tienda_id}, {"_id": 1}
        )
        if existe is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Producto no encontrado",
            )
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Stock insuficiente: la cantidad no puede quedar en negativo",
        )

    await _registrar_movimiento(
        producto_id=str(oid),
        nombre_producto=actualizado["nombre"],
        tipo="entrada" if delta > 0 else "salida",
        cantidad=abs(delta),
        tienda_id=tienda_id,
    )

    return ProductoOut(**doc_to_api(actualizado))


@_rutas.delete("/{producto_id}", response_model=MensajeOut)
async def eliminar_producto(
    producto_id: str,
    tienda_id: str = Depends(get_current_tienda),
    _dueno: dict = Depends(require_owner),
) -> MensajeOut:
    """Elimina un producto por ID. Los movimientos históricos se conservan."""
    oid: ObjectId = object_id_or_400(producto_id)
    eliminado = await get_db().productos.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )

    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Producto no encontrado",
        )

    await registrar_auditoria(
        "delete_product",
        actor=_dueno,
        store_id=tienda_id,
        details={
            "producto": eliminado.get("nombre"),
            "producto_id": str(oid),
            "barcode": get_barcode(eliminado),
            "precio": eliminado.get("precio_venta"),
        },
    )
    return MensajeOut(
        ok=True,
        mensaje=f"Producto '{eliminado.get('nombre', '')}' eliminado correctamente",
        id=str(oid),
    )


# Rutas sin prefijo: main.py las monta en /productos (canónico) y en
# /products (alias en inglés) para no duplicar la lógica.
router = _rutas

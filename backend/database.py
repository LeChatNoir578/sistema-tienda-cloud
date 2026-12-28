"""Conexión asíncrona a MongoDB Atlas con Motor e inicialización del esquema."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

import certifi
from bson import ObjectId
from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo import ASCENDING, DESCENDING
from pymongo.errors import DuplicateKeyError

from . import config
from .barcodes import normalizar_barcode
from .security import hash_password

logger = logging.getLogger("sistema_tienda.database")

_client: Optional[AsyncIOMotorClient] = None
_db: Optional[AsyncIOMotorDatabase] = None
DEFAULT_TENANT_ID = "000000000000000000000001"


def _requires_tls(uri: str) -> bool:
    """Atlas (mongodb+srv o *.mongodb.net) siempre requiere TLS."""
    lowered = uri.lower()
    return (
        uri.startswith("mongodb+srv://")
        or "tls=true" in lowered
        or "ssl=true" in lowered
        or ".mongodb.net" in lowered
    )


def get_client() -> AsyncIOMotorClient:
    """Crea (una sola vez) el cliente de Motor con el CA de certifi."""
    global _client
    if _client is None:
        if not config.MONGODB_URI:
            raise RuntimeError(
                "MONGODB_URI no está configurada. Define la cadena de conexión "
                "de MongoDB Atlas en el entorno."
            )

        kwargs: dict = {
            "serverSelectionTimeoutMS": 10_000,
            "connectTimeoutMS": 10_000,
            "socketTimeoutMS": 30_000,
            "retryWrites": True,
            "tz_aware": True,
            "appname": "sistema-tienda-api",
        }
        if _requires_tls(config.MONGODB_URI):
            # Requisito de despliegue: validar el certificado de Atlas con certifi.
            kwargs["tls"] = True
            kwargs["tlsCAFile"] = certifi.where()

        _client = AsyncIOMotorClient(config.MONGODB_URI, **kwargs)
    return _client


def get_db() -> AsyncIOMotorDatabase:
    """Devuelve la base de datos configurada."""
    global _db
    if _db is None:
        _db = get_client()[config.MONGODB_DB]
    return _db


async def _drop_legacy_indexes(db: AsyncIOMotorDatabase) -> None:
    """Elimina índices globales que impedirían datos iguales entre negocios."""
    legacy = {
        "productos": (
            "ux_productos_codigo_barras",
            "ux_productos_tienda_codigo_barras",
            "ix_productos_codigo_barras_sparse",
        ),
        "facturas": ("ux_facturas_folio",),
        "ventas_cuentas": ("ux_ventas_cuentas_folio",),
        "categories": (
            "ux_categories_nombre_lower",
            "ux_categories_base_nombre_lower",
        ),
    }
    for nombre_coleccion, indices in legacy.items():
        coleccion = db[nombre_coleccion]
        try:
            existentes = await coleccion.index_information()
        except Exception:  # noqa: BLE001
            continue
        for indice in indices:
            if indice in existentes:
                try:
                    await coleccion.drop_index(indice)
                except Exception as exc:  # noqa: BLE001
                    logger.warning(
                        "No se pudo eliminar el índice %s de %s: %s",
                        indice,
                        nombre_coleccion,
                        exc,
                    )


async def _backfill_barcodes(db: AsyncIOMotorDatabase) -> None:
    """Migra documentos viejos: lee ``codigo_barras`` y guarda en ``barcode``."""
    try:
        coleccion = db.productos
        documentos = await coleccion.find(
            {
                "$or": [
                    {"barcode": {"$exists": False}},
                    {"codigo_barras": {"$exists": True}},
                ]
            },
            {"codigo_barras": 1},
        ).to_list(None)
        for doc in documentos:
            if "codigo_barras" not in doc:
                continue
            valor = doc.get("codigo_barras")
            barcode = normalizar_barcode(valor) if valor is not None else None
            update: dict[str, Any] = {"$set": {"barcode": barcode}}
            update["$unset"] = {"codigo_barras": ""}
            await coleccion.update_one(
                {"_id": doc["_id"]}, update
            )
    except Exception as exc:  # noqa: BLE001
        logger.warning("No se pudo migrar codigos de barras: %s", exc)


async def _create_indexes(db: AsyncIOMotorDatabase) -> None:
    """Crea los índices de las colecciones del sistema (por negocio)."""
    # El usuario es único globalmente para que el login no sea ambiguo.
    await db.usuarios.create_index(
        "username", unique=True, name="ux_usuarios_username"
    )
    await db.usuarios.create_index(
        [("tienda_id", ASCENDING), ("username", ASCENDING)],
        unique=True,
        name="ux_usuarios_tienda_username",
    )

    await db.productos.create_index(
        [("tienda_id", ASCENDING), ("nombre", ASCENDING)],
        name="ix_productos_tienda_nombre",
    )
    await db.productos.create_index(
        [("tienda_id", ASCENDING), ("categoria", ASCENDING)],
        name="ix_productos_tienda_categoria",
    )
    await db.productos.create_index(
        [("tienda_id", ASCENDING), ("actualizado_en", DESCENDING)],
        name="ix_productos_tienda_actualizado",
    )
    await db.productos.create_index(
        [("tienda_id", ASCENDING), ("barcode", ASCENDING)],
        unique=True,
        name="ux_productos_tienda_barcode",
        partialFilterExpression={"barcode": {"$type": "string"}},
    )
    # Búsqueda directa por código: índice sparse (sin campos vacíos/nulos).
    await db.productos.create_index(
        "barcode",
        name="ix_productos_barcode_sparse",
        sparse=True,
    )
    # Ferretería: filtro y conteo de productos por anaquel.
    await db.productos.create_index(
        [("tienda_id", ASCENDING), ("shelf_id", ASCENDING)],
        name="ix_productos_tienda_anaquel",
    )

    # Categorías: siempre aisladas por tienda (sin catálogo base global).
    await db.categories.create_index(
        [("tienda_id", ASCENDING), ("nombre_lower", ASCENDING)],
        unique=True,
        name="ux_categories_tienda_nombre_lower",
        partialFilterExpression={"tienda_id": {"$type": "string"}},
    )
    await db.categories.create_index("nombre", name="ix_categories_nombre")

    # Fiado / deudores: una cuenta activa por persona y negocio.
    await db.debtors.create_index(
        [("tienda_id", ASCENDING), ("name_lower", ASCENDING)],
        unique=True,
        name="ux_debtors_tienda_nombre",
    )
    await db.debtors.create_index(
        [("tienda_id", ASCENDING), ("total_debt", DESCENDING)],
        name="ix_debtors_tienda_deuda",
    )

    # Importes (envases) y encargos: listas por negocio, más recientes primero.
    await db.deposits.create_index(
        [("tienda_id", ASCENDING), ("created_at", DESCENDING)],
        name="ix_deposits_tienda_fecha",
    )
    await db.orders.create_index(
        [("tienda_id", ASCENDING), ("created_at", DESCENDING)],
        name="ix_orders_tienda_fecha",
    )

    # Respaldos: se conservan los últimos 7 por tienda.
    await db.backups.create_index(
        [("tienda_id", ASCENDING), ("creado_en", DESCENDING)],
        name="ix_backups_tienda_fecha",
    )

    # Auditoría y errores del panel de administración.
    await db.audit_logs.create_index(
        [("store_id", ASCENDING), ("created_at", DESCENDING)],
        name="ix_audit_logs_tienda_fecha",
    )
    await db.audit_logs.create_index(
        [("action", ASCENDING), ("created_at", DESCENDING)],
        name="ix_audit_logs_accion_fecha",
    )
    await db.error_logs.create_index(
        [("created_at", DESCENDING)], name="ix_error_logs_fecha"
    )

    # Modo Ganado: animales (con genealogía) e insumos por tienda.
    await db.livestock.create_index(
        [("tienda_id", ASCENDING), ("status", ASCENDING)],
        name="ix_livestock_tienda_estado",
    )
    await db.livestock.create_index(
        [("tienda_id", ASCENDING), ("species", ASCENDING)],
        name="ix_livestock_tienda_especie",
    )
    await db.livestock.create_index(
        [("tienda_id", ASCENDING), ("mother_id", ASCENDING)],
        name="ix_livestock_tienda_madre",
    )
    await db.livestock.create_index(
        [("tienda_id", ASCENDING), ("father_id", ASCENDING)],
        name="ix_livestock_tienda_padre",
    )
    await db.livestock.create_index(
        [("tienda_id", ASCENDING), ("next_step_date", ASCENDING)],
        name="ix_livestock_tienda_siguiente_paso",
    )
    await db.ranch_supplies.create_index(
        [("tienda_id", ASCENDING), ("name", ASCENDING)],
        name="ix_ranch_supplies_tienda_nombre",
    )
    await db.suppliers.create_index(
        [
            ("store_id", ASCENDING),
            ("business_mode", ASCENDING),
            ("next_visit_date", ASCENDING),
        ],
        name="ix_suppliers_store_modo_fecha",
    )
    await db.supplier_invoices.create_index(
        [
            ("store_id", ASCENDING),
            ("business_mode", ASCENDING),
            ("created_at", DESCENDING),
        ],
        name="ix_supplier_invoices_store_modo_fecha",
    )

    # Ferretería: cotizaciones por tienda.
    await db.hardware_quotes.create_index(
        [("tienda_id", ASCENDING), ("status", ASCENDING), ("created_at", DESCENDING)],
        name="ix_hardware_quotes_tienda",
    )

    # Ferretería: anaqueles aislados por tienda y giro.
    await db.hardware_shelves.create_index(
        [
            ("store_id", ASCENDING),
            ("business_mode", ASCENDING),
            ("sort_order", ASCENDING),
        ],
        name="ix_hardware_shelves_store_modo",
    )
    await db.hardware_shelves.create_index(
        [("tienda_id", ASCENDING), ("nombre_key", ASCENDING)],
        name="ix_hardware_shelves_tienda_nombre",
    )

    # Turnos de caja por tienda.
    await db.shifts.create_index(
        [("tienda_id", ASCENDING), ("status", ASCENDING), ("opened_at", DESCENDING)],
        name="ix_shifts_tienda_estado",
    )

    # Modo Comida: menú y cuentas abiertas por tienda.
    await db.menu_items.create_index(
        [("tienda_id", ASCENDING), ("category", ASCENDING)],
        name="ix_menu_items_tienda_categoria",
    )
    await db.menu_items.create_index(
        [("tienda_id", ASCENDING), ("name", ASCENDING)],
        name="ix_menu_items_tienda_nombre",
    )
    await db.open_orders.create_index(
        [("tienda_id", ASCENDING), ("cobrada", ASCENDING), ("created_at", ASCENDING)],
        name="ix_open_orders_tienda_fecha",
    )
    await db.open_orders.create_index(
        [("tienda_id", ASCENDING), ("order_type", ASCENDING)],
        name="ix_open_orders_tienda_tipo",
    )

    # Idempotencia offline: un client_tx_id por tienda (único).
    await db.sync_tx.create_index(
        [("tienda_id", ASCENDING), ("client_tx_id", ASCENDING)],
        unique=True,
        name="ux_sync_tx_tienda_client",
    )
    # Índices sparse donde también se guarda client_tx_id en el documento.
    for coleccion in (
        "productos",
        "ventas_cuentas",
        "facturas",
        "debtors",
        "deposits",
        "orders",
    ):
        await db[coleccion].create_index(
            "client_tx_id",
            name=f"ix_{coleccion}_client_tx_id",
            sparse=True,
        )

    await db.facturas.create_index(
        [("tienda_id", ASCENDING), ("folio", ASCENDING)],
        unique=True,
        name="ux_facturas_tienda_folio",
    )
    await db.facturas.create_index(
        [("tienda_id", ASCENDING), ("fecha", DESCENDING)],
        name="ix_facturas_tienda_fecha",
    )
    await db.facturas.create_index(
        [("tienda_id", ASCENDING), ("usuario_id", ASCENDING)],
        name="ix_facturas_tienda_usuario",
    )

    await db.movimientos_inventario.create_index(
        [("tienda_id", ASCENDING), ("producto_id", ASCENDING), ("fecha", DESCENDING)],
        name="ix_movimientos_tienda_producto_fecha",
    )
    await db.movimientos_inventario.create_index(
        [("tienda_id", ASCENDING), ("fecha", DESCENDING)],
        name="ix_movimientos_tienda_fecha",
    )

    # Ventas y cortes: fecha exacta en UTC y etiquetas locales de la tienda.
    await db.ventas_cuentas.create_index(
        [("tienda_id", ASCENDING), ("folio", ASCENDING)],
        unique=True,
        name="ux_ventas_tienda_folio",
    )
    await db.ventas_cuentas.create_index(
        [("tienda_id", ASCENDING), ("fecha", DESCENDING)],
        name="ix_ventas_tienda_fecha",
    )
    await db.ventas_cuentas.create_index(
        [("tienda_id", ASCENDING), ("dia_str", ASCENDING), ("fecha", DESCENDING)],
        name="ix_ventas_tienda_dia_fecha",
    )
    await db.ventas_cuentas.create_index(
        [("tienda_id", ASCENDING), ("semana_iso", ASCENDING)],
        name="ix_ventas_tienda_semana",
    )
    await db.ventas_cuentas.create_index(
        [("tienda_id", ASCENDING), ("mes_str", ASCENDING)],
        name="ix_ventas_tienda_mes",
    )


async def _asegurar_tenant_unico(db: AsyncIOMotorDatabase) -> str:
    """Garantiza un tenant por defecto y devuelve su ``tienda_id``."""
    ahora = datetime.now(timezone.utc)
    tenant = await db.negocios.find_one({"_id": ObjectId(DEFAULT_TENANT_ID)})
    if tenant is None:
        try:
            await db.negocios.insert_one(
                {
                    "_id": ObjectId(DEFAULT_TENANT_ID),
                    "nombre": config.TIENDA_NOMBRE,
                    "creado_en": ahora,
                }
            )
        except DuplicateKeyError:
            pass
    return DEFAULT_TENANT_ID


async def _backfill_tienda_id(db: AsyncIOMotorDatabase, tienda_id: str) -> None:
    """Asigna el negocio por defecto a documentos creados antes del multinegocio."""
    colecciones: list[tuple[Any, str]] = [
        (db.usuarios, "usuarios"),
        (db.productos, "productos"),
        (db.facturas, "facturas"),
        (db.movimientos_inventario, "movimientos_inventario"),
        (db.ventas_cuentas, "ventas_cuentas"),
    ]
    for coleccion, nombre in colecciones:
        filtro = {"tienda_id": {"$exists": False}}
        if nombre == "usuarios":
            # El superadmin no pertenece a ninguna tienda.
            filtro["role"] = {"$ne": "superadmin"}
        try:
            await coleccion.update_many(
                filtro,
                {"$set": {"tienda_id": tienda_id}},
            )
        except Exception as exc:  # noqa: BLE001
            logger.warning("No se pudo migrar %s al tenant: %s", nombre, exc)

    # Los contadores de folios se particionan por negocio para que dos tiendas
    # puedan emitir V-AAAAMMDD-001 el mismo día sin colisionar.
    try:
        await db.contadores.update_many(
            {"tienda_id": {"$exists": False}},
            {"$set": {"tienda_id": tienda_id}},
        )
        antiguos = await db.contadores.find({"_id": {"$not": {"$regex": "^.+:"}}}).to_list(None)
        for contador in antiguos:
            await db.contadores.delete_one({"_id": contador["_id"]})
            await db.contadores.update_one(
                {"_id": f"{contador.get('tienda_id', tienda_id)}:{contador['_id']}"},
                {"$set": {"secuencia": contador.get("secuencia", 0)}},
                upsert=True,
            )
    except Exception as exc:  # noqa: BLE001
        logger.warning("No se pudieron migrar los contadores: %s", exc)


async def _backfill_categorias(db: AsyncIOMotorDatabase) -> None:
    """Asigna a su tienda las categorías antiguas usadas por un solo negocio."""
    try:
        cursor = db.categories.find(
            {"base": {"$ne": True}, "tienda_id": {"$exists": False}},
            {"_id": 1, "nombre": 1},
        )
        async for categoria in cursor:
            nombre = str(categoria.get("nombre") or "")
            if not nombre:
                continue
            tiendas = await db.productos.distinct(
                "tienda_id", {"categoria": nombre}
            )
            tiendas = sorted({str(t) for t in tiendas if t})
            if len(tiendas) == 1:
                await db.categories.update_one(
                    {"_id": categoria["_id"], "tienda_id": {"$exists": False}},
                    {
                        "$set": {
                            "tienda_id": tiendas[0],
                            "store_id": tiendas[0],
                        }
                    },
                )
    except Exception as exc:  # noqa: BLE001
        logger.warning("No se pudieron migrar categorías legadas: %s", exc)


async def _backfill_roles(db: AsyncIOMotorDatabase) -> None:
    """Cuentas existentes pasan a `owner` (dueño) sin romper su login."""
    ahora = datetime.now(timezone.utc)
    try:
        await db.usuarios.update_many(
            {"role": {"$exists": False}},
            {"$set": {"role": "owner", "active": True}},
        )
        await db.usuarios.update_many(
            {"active": {"$exists": False}}, {"$set": {"active": True}}
        )
        await db.usuarios.update_many(
            {"store_id": {"$exists": False}, "tienda_id": {"$exists": True}},
            {"$set": {"store_id": "$tienda_id"}},
        )
        await db.usuarios.update_many(
            {"display_name": {"$exists": False}},
            {"$set": {"display_name": "Dueño", "actualizado_en": ahora}},
        )
        # Quienes tenían rol de vendedor no deberían quedar como dueño.
        await db.usuarios.update_many(
            {"role": "owner", "rol": {"$in": ["vendedor", "cajero", "cashier"]}},
            {"$set": {"role": "cashier"}},
        )
    except Exception as exc:  # noqa: BLE001
        logger.warning("No se pudieron normalizar los roles: %s", exc)


async def _seed_superadmin(db: AsyncIOMotorDatabase) -> None:
    """Crea la cuenta superadmin desde el entorno (no en registro público)."""
    if not config.SUPERADMIN_EMAIL or not config.SUPERADMIN_PASSWORD:
        return
    email = config.SUPERADMIN_EMAIL.strip().lower()
    existente = await db.usuarios.find_one({"username": email})
    if existente is not None:
        # La variable de entorno es la fuente de verdad: si cambias
        # SUPERADMIN_PASSWORD en Render, el nuevo valor aplica al desplegar.
        await db.usuarios.update_one(
            {"_id": existente["_id"]},
            {
                "$set": {
                    "role": "superadmin",
                    "rol": "superadmin",
                    "display_name": "Super Admin",
                    "active": True,
                    "subscription_status": "lifetime",
                    "subscription_expires_at": None,
                    "password_hash": hash_password(
                        config.SUPERADMIN_PASSWORD
                    ),
                }
            },
        )
        return
    try:
        await db.usuarios.insert_one(
            {
                "username": email,
                "password_hash": hash_password(config.SUPERADMIN_PASSWORD),
                "role": "superadmin",
                "rol": "superadmin",
                "display_name": "Super Admin",
                "active": True,
                "subscription_status": "lifetime",
                "subscription_expires_at": None,
                "creado_en": datetime.now(timezone.utc),
            }
        )
        logger.info("Cuenta superadmin asegurada.")
    except DuplicateKeyError:
        logger.info("El superadmin ya fue creado por otra instancia.")


async def _backfill_tiendas(db: AsyncIOMotorDatabase) -> None:
    """Campos de control de cada tienda con valores por defecto."""
    await db.negocios.update_many(
        {"status": {"$exists": False}}, {"$set": {"status": "active"}}
    )
    await db.negocios.update_many(
        {"plan": {"$exists": False}}, {"$set": {"plan": "pilot"}}
    )
    await db.negocios.update_many(
        {"payment_status": {"$exists": False}},
        {"$set": {"payment_status": "pending"}},
    )
    await db.negocios.update_many(
        {"business_mode": {"$exists": False}},
        {"$set": {"business_mode": "retail"}},
    )
    # Suscripciones: las tiendas existentes conservan acceso vitalicio;
    # los registros nuevos se crean explícitamente en "preview".
    # "trial" era el esquema anterior: se migra a lifetime para no bloquear
    # cuentas que ya estaban usando la app.
    await db.negocios.update_many(
        {"subscription_status": "trial"},
        {"$set": {"subscription_status": "lifetime"}},
    )
    await db.negocios.update_many(
        {
            "$or": [
                {"subscription_status": {"$exists": False}},
                {"subscription_status": None},
                {"subscription_status": ""},
            ]
        },
        {"$set": {"subscription_status": "lifetime"}},
    )
    # El estado lifetime es terminal: nunca arrastra fecha de vencimiento.
    await db.negocios.update_many(
        {
            "subscription_status": "lifetime",
            "subscription_expires_at": {"$ne": None},
        },
        {"$set": {"subscription_expires_at": None}},
    )
    # La cuenta superadmin siempre conserva acceso vitalicio.
    await db.usuarios.update_many(
        {
            "$or": [
                {"role": {"$in": ["superadmin", "super_admin"]}},
                {"rol": {"$in": ["superadmin", "super_admin"]}},
            ]
        },
        {
            "$set": {
                "subscription_status": "lifetime",
                "subscription_expires_at": None,
            }
        },
    )
    await db.negocios.update_many(
        {"free_item_limit": {"$exists": False}},
        {"$set": {"free_item_limit": 10}},
    )
    await db.negocios.update_many(
        {"default_price_multiplier": {"$exists": False}},
        {"$set": {"default_price_multiplier": 1.22}},
    )
    await db.negocios.update_many(
        {"round_sale_price": {"$exists": False}},
        {"$set": {"round_sale_price": False}},
    )
    # Configuración regional (defaults de México; no afecta a tiendas ya creadas).
    await db.negocios.update_many(
        {"language": {"$exists": False}}, {"$set": {"language": "es"}}
    )
    await db.negocios.update_many(
        {"currency_code": {"$exists": False}},
        {"$set": {"currency_code": "MXN"}},
    )
    await db.negocios.update_many(
        {"currency_symbol": {"$exists": False}},
        {"$set": {"currency_symbol": "$"}},
    )
    await db.negocios.update_many(
        {"country_phone_code": {"$exists": False}},
        {"$set": {"country_phone_code": "52"}},
    )
    await db.negocios.update_many(
        {"timezone": {"$exists": False}},
        {"$set": {"timezone": "America/Mexico_City"}},
    )


async def _seed_admin(db: AsyncIOMotorDatabase, tienda_id: str) -> None:
    """Crea el usuario inicial sólo si ADMIN_PASSWORD está configurada."""
    existe = await db.usuarios.count_documents(
        {"tienda_id": tienda_id, "username": config.ADMIN_USERNAME}
    )
    if existe:
        return
    if not config.ADMIN_PASSWORD:
        logger.warning(
            "ADMIN_PASSWORD no está configurada: no se crea el usuario "
            "inicial '%s'.",
            config.ADMIN_USERNAME,
        )
        return

    admin_doc = {
        "tienda_id": tienda_id,
        "store_id": tienda_id,
        "role": "owner",
        "display_name": "Dueño",
        "active": True,
        "username": config.ADMIN_USERNAME,
        "password_hash": hash_password(config.ADMIN_PASSWORD),
        "nombre_tienda": config.TIENDA_NOMBRE,
        "rol": "admin",
        "business_mode": "retail",
        "creado_en": datetime.now(timezone.utc),
    }
    try:
        await db.usuarios.insert_one(admin_doc)
        logger.warning(
            "Usuario inicial '%s' creado. Cambia su contraseña en producción.",
            config.ADMIN_USERNAME,
        )
    except DuplicateKeyError:
        # Otra instancia de Render ganó la carrera de arranque.
        logger.info("El usuario inicial ya fue creado por otra instancia.")


async def init_db() -> AsyncIOMotorDatabase:
    """Hace ping, crea índices y garantiza el negocio inicial (idempotente)."""
    db = get_db()
    await db.command("ping")
    tienda_id = await _asegurar_tenant_unico(db)
    await _backfill_tienda_id(db, tienda_id)
    await _backfill_categorias(db)
    await _drop_legacy_indexes(db)
    await _backfill_barcodes(db)
    await _create_indexes(db)
    await _backfill_roles(db)
    await _backfill_tiendas(db)
    await _seed_admin(db, tienda_id)
    await _seed_superadmin(db)
    logger.info(
        "MongoDB Atlas conectado (base de datos: %s).", config.MONGODB_DB
    )
    return db


async def close_db() -> None:
    """Cierra el cliente de Motor al apagar la aplicación."""
    global _client, _db
    if _client is not None:
        _client.close()
        logger.info("Conexión con MongoDB cerrada.")
    _client = None
    _db = None

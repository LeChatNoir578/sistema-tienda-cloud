"""Conexión asíncrona a MongoDB Atlas con Motor e inicialización del esquema."""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Optional

import certifi
from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo import ASCENDING, DESCENDING
from pymongo.errors import DuplicateKeyError

from . import config
from .security import hash_password

logger = logging.getLogger("sistema_tienda.database")

_client: Optional[AsyncIOMotorClient] = None
_db: Optional[AsyncIOMotorDatabase] = None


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


async def _create_indexes(db: AsyncIOMotorDatabase) -> None:
    """Crea los índices de las colecciones del sistema."""
    await db.usuarios.create_index(
        "username", unique=True, name="ux_usuarios_username"
    )

    await db.productos.create_index("nombre", name="ix_productos_nombre")
    await db.productos.create_index("categoria", name="ix_productos_categoria")
    await db.productos.create_index(
        [("actualizado_en", DESCENDING)], name="ix_productos_actualizado"
    )
    await db.productos.create_index(
        "codigo_barras",
        unique=True,
        name="ux_productos_codigo_barras",
        partialFilterExpression={"codigo_barras": {"$type": "string"}},
    )

    await db.facturas.create_index("folio", unique=True, name="ux_facturas_folio")
    await db.facturas.create_index(
        [("fecha", DESCENDING)], name="ix_facturas_fecha"
    )
    await db.facturas.create_index(
        [("usuario_id", ASCENDING)], name="ix_facturas_usuario"
    )

    await db.movimientos_inventario.create_index(
        [("producto_id", ASCENDING), ("fecha", DESCENDING)],
        name="ix_movimientos_producto_fecha",
    )
    await db.movimientos_inventario.create_index(
        [("fecha", DESCENDING)], name="ix_movimientos_fecha"
    )

    # Ventas y cortes: fecha exacta en UTC y etiquetas locales de la tienda.
    await db.ventas_cuentas.create_index(
        "folio", unique=True, name="ux_ventas_cuentas_folio"
    )
    await db.ventas_cuentas.create_index(
        [("fecha", DESCENDING)], name="ix_ventas_cuentas_fecha"
    )
    await db.ventas_cuentas.create_index(
        [("dia_str", ASCENDING), ("fecha", DESCENDING)],
        name="ix_ventas_cuentas_dia_fecha",
    )
    await db.ventas_cuentas.create_index(
        "semana_iso", name="ix_ventas_cuentas_semana"
    )
    await db.ventas_cuentas.create_index(
        "mes_str", name="ix_ventas_cuentas_mes"
    )


async def _seed_admin(db: AsyncIOMotorDatabase) -> None:
    """Crea admin/admin123 si la colección de usuarios está vacía."""
    if await db.usuarios.count_documents({}) > 0:
        return

    admin_doc = {
        "username": config.ADMIN_USERNAME,
        "password_hash": hash_password(config.ADMIN_PASSWORD),
        "nombre_tienda": config.TIENDA_NOMBRE,
        "rol": "admin",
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
    """Hace ping, crea índices y siembra el usuario administrador (idempotente)."""
    db = get_db()
    await db.command("ping")
    await _create_indexes(db)
    await _seed_admin(db)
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

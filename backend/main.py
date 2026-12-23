"""Punto de entrada de la API FastAPI del Sistema de Tienda Cloud."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from . import config
from .database import close_db, get_db, init_db
from .errores import registrar_error
from .suscripciones import SuscripcionError
from .routes import (
    admin,
    asistente,
    auth,
    backup,
    categorias,
    comida,
    deudores,
    empleados,
    extras,
    ferreteria,
    ganado,
    facturas,
    productos,
    reportes,
    sync,
    tienda,
    turnos,
    voz,
    ventas,
)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
)
logger = logging.getLogger("sistema_tienda")


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Inicializa Atlas al arrancar y cierra Motor al apagar."""
    app.state.db_ready = False
    if config.IS_DEFAULT_SECRET:
        logger.warning(
            "SECRET_KEY está usando el valor de desarrollo. "
            "Configura una clave segura en Render."
        )
    try:
        await init_db()
        app.state.db_ready = True
    except Exception as exc:  # noqa: BLE001
        logger.error(
            "MongoDB no disponible al arrancar (%s). La API responderá en modo "
            "degradado y reintentará en /api/v1/health.",
            exc,
        )
    yield
    await close_db()


app = FastAPI(
    title="Sistema de Tienda Cloud API",
    description=(
        "API de inventario y facturación para tienda. "
        "FastAPI + MongoDB Atlas (Motor)."
    ),
    version="2.35.0",
    lifespan=lifespan,
)

@app.exception_handler(SuscripcionError)
async def _suscripcion_error(
    request: Request, exc: SuscripcionError
) -> JSONResponse:
    """402 con el cuerpo exacto que espera la app (límite o vencido)."""
    return JSONResponse(status_code=exc.status_code, content=exc.payload)


app.add_middleware(
    CORSMiddleware,
    allow_origins=config.CORS_ORIGINS,
    allow_credentials=False,
    allow_methods=["*"],  # incluye PUT, PATCH, POST, GET, DELETE, OPTIONS
    allow_headers=["*"],
    expose_headers=["*"],
)

app.include_router(auth.router, prefix="/api/v1")
app.include_router(admin.router, prefix="/api/v1")
app.include_router(asistente.router, prefix="/api/v1")
app.include_router(backup.router, prefix="/api/v1")
app.include_router(categorias.router, prefix="/api/v1")
app.include_router(categorias.router_es, prefix="/api/v1")
app.include_router(deudores.router, prefix="/api/v1")
app.include_router(deudores.router_es, prefix="/api/v1")
app.include_router(extras.router_deposits, prefix="/api/v1")
app.include_router(extras.router_deposits_es, prefix="/api/v1")
app.include_router(extras.router_orders, prefix="/api/v1")
app.include_router(extras.router_orders_es, prefix="/api/v1")
app.include_router(ganado.router, prefix="/api/v1")
app.include_router(ganado.router_insumos, prefix="/api/v1")
app.include_router(ferreteria.router, prefix="/api/v1")
app.include_router(ferreteria.router_shelves, prefix="/api/v1")
app.include_router(empleados.router, prefix="/api/v1")
app.include_router(empleados.router_es, prefix="/api/v1")
app.include_router(sync.router, prefix="/api/v1")
app.include_router(comida.router_menu, prefix="/api/v1")
app.include_router(comida.router_pedidos, prefix="/api/v1")
app.include_router(tienda.router, prefix="/api/v1")
app.include_router(tienda.router_stores, prefix="/api/v1")
app.include_router(turnos.router, prefix="/api/v1")
app.include_router(voz.router, prefix="/api/v1")
app.include_router(productos.router, prefix="/api/v1/productos")
app.include_router(
    productos.router,
    prefix="/api/v1/products",
    tags=["Productos (alias)"],
)
app.include_router(facturas.router, prefix="/api/v1")
app.include_router(ventas.router, prefix="/api/v1")
app.include_router(reportes.router, prefix="/api/v1")


@app.exception_handler(Exception)
async def error_no_controlado(request: Request, exc: Exception):
    """Registra fallas inesperadas para el panel de administración."""
    logger.exception("Error no controlado en %s", request.url.path)
    try:
        import traceback

        await registrar_error(
            mensaje=str(exc) or exc.__class__.__name__,
            ruta=request.url.path,
            metodo=request.method,
            detalle=traceback.format_exc(),
        )
    except Exception:  # noqa: BLE001
        pass
    return JSONResponse(
        status_code=500,
        content={"detail": "Error interno del servidor"},
    )


@app.get("/", tags=["Sistema"])
async def root() -> dict:
    """Información básica del servicio."""
    return {
        "servicio": "Sistema de Tienda Cloud API",
        "version": app.version,
        "docs": "/docs",
        "health": "/api/v1/health",
    }


@app.get("/health", tags=["Sistema"])
async def health_root():
    """Health ligero para Render y monitoreo (sin prefijo)."""
    return await health()


@app.get("/api/v1/health", tags=["Sistema"])
async def health():
    """Ping real a MongoDB Atlas para health checks de Render."""
    try:
        await get_db().command("ping")
        if not getattr(app.state, "db_ready", False):
            await init_db()
            app.state.db_ready = True
        return {"status": "ok", "database": "connected"}
    except Exception as exc:  # noqa: BLE001
        logger.warning("Health check falló: %s", exc)
        return JSONResponse(
            status_code=503,
            content={
                "status": "error",
                "database": "disconnected",
                "detail": str(exc)[:200],
            },
        )

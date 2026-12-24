"""Punto de entrada de la API FastAPI del Sistema de Tienda Cloud."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from typing import Any

from fastapi import FastAPI, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from . import config
from .database import close_db, get_db, init_db
from .errores import registrar_error
from .rate_limit import RateLimiter
from .security import decode_access_token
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
    notas_proveedor,
    notas_suplidor,
    productos,
    proveedores,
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
    version="2.48.3",
    lifespan=lifespan,
)

@app.exception_handler(SuscripcionError)
async def _suscripcion_error(
    request: Request, exc: SuscripcionError
) -> JSONResponse:
    """402 con el cuerpo exacto que espera la app (límite o vencido)."""
    return JSONResponse(status_code=exc.status_code, content=exc.payload)


def _campo_validacion(loc: Any) -> str:
    """Nombre legible y exacto del campo que falló (body.actions[0].type)."""
    partes = [
        str(p)
        for p in (loc or ())
        if str(p) not in ("body", "query", "path", "header", "cookie")
    ]
    if not partes:
        return "solicitud"
    salida = partes[0]
    for parte in partes[1:]:
        if parte.isdigit():
            salida += f"[{parte}]"
        else:
            salida += f".{parte}"
    return salida


def _mensaje_validacion(campo: str, tipo: str, mensaje: str) -> str:
    if tipo == "missing":
        return f"Falta el campo obligatorio '{campo}'."
    if tipo in ("string_too_short", "too_short"):
        return f"El campo '{campo}' está vacío o es demasiado corto."
    if tipo in ("string_too_long", "too_long"):
        return f"El campo '{campo}' es demasiado largo."
    if tipo in ("int_parsing", "float_parsing", "decimal_parsing"):
        return f"El campo '{campo}' debe ser un número válido."
    if tipo == "string_type":
        return f"El campo '{campo}' debe ser texto."
    if tipo == "list_type":
        return f"El campo '{campo}' debe ser una lista."
    if tipo == "dict_type":
        return f"El campo '{campo}' debe ser un objeto."
    if tipo == "json_invalid":
        return "El cuerpo de la solicitud no es un JSON válido."
    limpio = str(mensaje or "Valor inválido").replace("Value error, ", "")
    return f"El campo '{campo}': {limpio}"


@app.exception_handler(RequestValidationError)
async def _validacion_error(
    request: Request, exc: RequestValidationError
) -> JSONResponse:
    """400 legible: registra el campo exacto que falló y lo explica al usuario."""
    detalles: list[dict[str, Any]] = []
    mensajes: list[str] = []
    campos: list[str] = []
    for error in exc.errors():
        loc = error.get("loc") or ()
        campo = _campo_validacion(loc)
        tipo = str(error.get("type") or "")
        mensaje = _mensaje_validacion(
            campo, tipo, str(error.get("msg") or "")
        )
        if campo not in campos:
            campos.append(campo)
        if mensaje not in mensajes:
            mensajes.append(mensaje)
        detalles.append(
            {
                "field": campo,
                "loc": [str(p) for p in loc],
                "type": tipo,
                "msg": mensaje,
            }
        )
    logger.warning(
        "Validación falló en %s %s | campos=%s | errores=%s",
        request.method,
        request.url.path,
        ",".join(campos) or "solicitud",
        detalles,
    )
    return JSONResponse(
        status_code=status.HTTP_400_BAD_REQUEST,
        content={
            "detail": mensajes[0] if len(mensajes) == 1 else " ".join(mensajes),
            "field": campos[0] if campos else "solicitud",
            "fields": campos,
            "errors": detalles,
        },
        headers=_CABECERAS_SEGURIDAD,
    )


_limitador_auth = RateLimiter(config.RATE_LIMIT_AUTH)
_limitador_ia = RateLimiter(config.RATE_LIMIT_AI)

_CABECERAS_SEGURIDAD = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "strict-origin-when-cross-origin",
    "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
    "Permissions-Policy": (
        "camera=(self), microphone=(self), geolocation=(), payment=()"
    ),
    "Cache-Control": "no-store",
}


def _ip_cliente(request: Request) -> str:
    """IP del cliente; Render entrega el origen real en X-Forwarded-For."""
    reenviada = request.headers.get("x-forwarded-for", "")
    if reenviada:
        # El proxy de Render agrega la IP real al final; usar la primera
        # permitiría saltarse el límite falsificando la cabecera.
        partes = [p.strip() for p in reenviada.split(",") if p.strip()]
        if partes:
            return partes[-1]
    return request.client.host if request.client else "desconocido"


def _clave_ia(request: Request) -> str:
    """Límite por usuario autenticado (o IP si aún no hay token válido)."""
    cabecera = request.headers.get("authorization", "")
    if cabecera.lower().startswith("bearer "):
        payload = decode_access_token(cabecera[7:].strip())
        sub = (payload or {}).get("sub")
        if sub:
            return f"usuario:{sub}"
    return f"ip:{_ip_cliente(request)}"


@app.middleware("http")
async def limitar_peticiones(request: Request, call_next):
    """Protege login/registro y la cuota de Groq con ventanas de 1 minuto."""
    if request.method == "OPTIONS":
        return await call_next(request)

    ruta = request.url.path.rstrip("/") or "/"
    limitador: RateLimiter | None = None
    clave = ""
    if ruta in ("/api/v1/auth/login", "/api/v1/auth/register"):
        limitador = _limitador_auth
        clave = f"ip:{_ip_cliente(request)}"
    elif (
        ruta.startswith("/api/v1/voice/")
        or ruta
        in (
            "/api/v1/invoices/parse-photo",
            "/api/v1/supplier-notes/parse-voice",
        )
    ):
        limitador = _limitador_ia
        clave = _clave_ia(request)

    if limitador is not None:
        permitido, espera = limitador.hit(clave)
        if not permitido:
            return JSONResponse(
                status_code=429,
                content={
                    "detail": (
                        "Demasiados intentos. Espera un minuto e intenta "
                        "de nuevo."
                    )
                },
                headers={"Retry-After": str(espera), **_CABECERAS_SEGURIDAD},
            )
    return await call_next(request)


@app.middleware("http")
async def cabeceras_seguridad(request: Request, call_next):
    response = await call_next(request)
    for nombre, valor in _CABECERAS_SEGURIDAD.items():
        response.headers.setdefault(nombre, valor)
    return response


# CORS se agrega al final para quedar en la capa más externa y también
# aplicar a las respuestas 429 de los limitadores.
app.add_middleware(
    CORSMiddleware,
    allow_origins=config.CORS_ORIGINS,
    allow_origin_regex=config.CORS_ORIGIN_REGEX or None,
    allow_credentials=False,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=[
        "Authorization",
        "Content-Type",
        "Accept",
        "X-MaLife-Preview-Mode",
    ],
    expose_headers=["Retry-After"],
)

if "*" in config.CORS_ORIGINS:
    logger.warning(
        "ALLOWED_ORIGINS contiene '*': restringe los orígenes en producción."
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
app.include_router(proveedores.router, prefix="/api/v1")
app.include_router(notas_proveedor.router, prefix="/api/v1")
app.include_router(notas_suplidor.router, prefix="/api/v1")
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
            content={"status": "error", "database": "disconnected"},
        )

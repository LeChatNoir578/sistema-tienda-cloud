"""Rutas de autenticación."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, status
from pymongo.errors import DuplicateKeyError

from .. import config
from ..countries import defaults_country, regionales_de_tienda
from ..database import DEFAULT_TENANT_ID, get_db
from ..dependencies import (
    get_current_user,
    nombre_empleado,
    rol_efectivo,
)
from ..rate_limit import RateLimiter
from ..models import LoginRequest, RegisterRequest, TokenResponse, UsuarioOut
from ..security import create_access_token, hash_password, verify_password
from ..serializers import doc_to_api
from ..suscripciones import datos_suscripcion

router = APIRouter(prefix="/auth", tags=["Autenticación"])

MODOS_NEGOCIO = {"retail", "food", "livestock", "hardware"}

# Segunda capa contra fuerza bruta distribuida sobre una misma cuenta.
_login_por_usuario = RateLimiter(config.RATE_LIMIT_AUTH)


def _modo_guardado(usuario: dict) -> Optional[str]:
    """Giro propio del empleado, si está guardado y es válido."""
    modo = str(usuario.get("business_mode") or "").strip()
    return modo if modo in MODOS_NEGOCIO else None


def _modo_sesion(usuario: dict, rol: str, tienda_doc: Optional[dict]) -> Optional[str]:
    """Giro que debe usar la sesión.

    - Superadmin: sin giro fijo (None).
    - Empleado/cajero: su ``business_mode`` guardado; los empleados antiguos
      sin el campo pertenecen únicamente a retail.
    - Dueño: el giro vigente de la tienda.
    """
    if rol == "superadmin":
        return None
    if rol == "cashier":
        return _modo_guardado(usuario) or "retail"
    modo_tienda = str((tienda_doc or {}).get("business_mode") or "retail").strip()
    return modo_tienda if modo_tienda in MODOS_NEGOCIO else "retail"


@router.post("/register", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
async def register(payload: RegisterRequest) -> TokenResponse:
    """Crea un negocio nuevo con su propio usuario administrador.

    Cada negocio recibe un ``tienda_id`` y desde ese momento inventario,
    facturas, cortes y movimientos quedan aislados del resto.
    """
    db = get_db()

    if await db.usuarios.find_one({"username": payload.username}, {"_id": 1}):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ese usuario ya está en uso. Elige otro.",
        )

    ahora = datetime.now(timezone.utc)
    tienda_oid = ObjectId()
    regionales = defaults_country(payload.country)
    negocio_doc = {
        "_id": tienda_oid,
        "nombre": payload.nombre_tienda,
        "business_mode": payload.business_mode,
        "country": payload.country,
        "language": "es",
        **regionales,
        "status": "active",
        "plan": "pilot",
        "payment_status": "pending",
        "subscription_status": "preview",
        "free_item_limit": 10,
        "subscription_expires_at": None,
        "last_payment_at": None,
        "last_payment_notes": None,
        "default_price_multiplier": 1.22,
        "round_sale_price": False,
        "creado_en": ahora,
    }
    usuario_doc = {
        "tienda_id": str(tienda_oid),
        "store_id": str(tienda_oid),
        "username": payload.username,
        "password_hash": hash_password(payload.password),
        "nombre_tienda": payload.nombre_tienda,
        "rol": "admin",
        "role": "owner",
        "display_name": "Dueño",
        "business_mode": payload.business_mode,
        "active": True,
        "creado_en": ahora,
    }

    await db.negocios.insert_one(negocio_doc)
    try:
        resultado = await db.usuarios.insert_one(usuario_doc)
    except DuplicateKeyError as exc:
        # Otra petición ganó la carrera por el mismo usuario: no dejar negocio huérfano.
        await db.negocios.delete_one({"_id": tienda_oid})
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ese usuario ya está en uso. Elige otro.",
        ) from exc

    token = create_access_token(
        user_id=str(resultado.inserted_id),
        username=payload.username,
        rol="admin",
        tienda=payload.nombre_tienda,
        tienda_id=str(tienda_oid),
        role="owner",
        employee_name="Dueño",
        business_mode=payload.business_mode,
    )
    return TokenResponse(
        access_token=token,
        token_type="bearer",
        tienda=payload.nombre_tienda,
        tienda_id=str(tienda_oid),
        role="owner",
        store_id=str(tienda_oid),
        employee_name="Dueño",
        business_mode=payload.business_mode,
        subscription_status="preview",
        free_item_limit=10,
        subscription_expires_at=None,
        subscription_record_count=0,
        language="es",
        currency_code=regionales["currency_code"],
        currency_symbol=regionales["currency_symbol"],
        country_phone_code=regionales["country_phone_code"],
        timezone=regionales["timezone"],
        country=payload.country,
    )


@router.post("/login", response_model=TokenResponse)
async def login(credentials: LoginRequest) -> TokenResponse:
    """Valida usuario/contraseña y entrega un JWT para consumir la API."""
    permitido, espera = _login_por_usuario.hit(
        credentials.username.strip().lower()
    )
    if not permitido:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Demasiados intentos. Espera un minuto e intenta de nuevo.",
            headers={"Retry-After": str(espera)},
        )
    usuario = await get_db().usuarios.find_one(
        {"username": credentials.username.strip().lower()}
    )

    if usuario is None or not verify_password(
        credentials.password, usuario.get("password_hash", "")
    ):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Usuario o contraseña incorrectos",
            headers={"WWW-Authenticate": "Bearer"},
        )

    if usuario.get("active") is False:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Tu cuenta está desactivada. Pide al dueño que la active.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    role = rol_efectivo(usuario)
    employee_name = nombre_empleado(usuario)
    tienda_doc: Optional[dict] = None

    if role == "superadmin":
        tienda = "Administrador Global"
        tienda_id: Optional[str] = None
    else:
        tienda = usuario.get("nombre_tienda") or "Mi Tienda"
        tienda_id = str(
            usuario.get("tienda_id")
            or usuario.get("store_id")
            or DEFAULT_TENANT_ID
        )
        # Suspender ≠ borrar: se rechaza el acceso sin tocar sus datos.
        if ObjectId.is_valid(tienda_id):
            tienda_doc = await get_db().negocios.find_one(
                {"_id": ObjectId(tienda_id)},
                {
                    "status": 1,
                    "business_mode": 1,
                    "country": 1,
                    "language": 1,
                    "currency_code": 1,
                    "currency_symbol": 1,
                    "country_phone_code": 1,
                    "timezone": 1,
                    "subscription_status": 1,
                    "free_item_limit": 1,
                    "subscription_expires_at": 1,
                },
            )
        if (tienda_doc or {}).get("status") == "suspended":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=(
                    "Tu cuenta está suspendida temporalmente. "
                    "Contacta a soporte."
                ),
            )
    modo_sesion = _modo_sesion(usuario, role, tienda_doc)
    sub = (
        await datos_suscripcion(tienda_doc or {}, tienda_id)
        if role != "superadmin"
        else {
            "subscription_status": "lifetime",
            "free_item_limit": 10,
            "subscription_expires_at": None,
            "subscription_record_count": 0,
        }
    )
    token = create_access_token(
        user_id=str(usuario["_id"]),
        username=usuario["username"],
        rol=usuario.get("rol", "vendedor"),
        tienda=tienda,
        tienda_id=tienda_id,
        role=role,
        employee_name=employee_name,
        business_mode=modo_sesion,
    )
    regionales = (
        regionales_de_tienda(tienda_doc) if role != "superadmin" else {}
    )
    return TokenResponse(
        access_token=token,
        token_type="bearer",
        tienda=tienda,
        tienda_id=tienda_id,
        role=role,
        store_id=tienda_id,
        employee_name=employee_name,
        business_mode=modo_sesion,
        subscription_status=sub["subscription_status"],
        free_item_limit=sub["free_item_limit"],
        subscription_expires_at=sub["subscription_expires_at"],
        subscription_record_count=sub["subscription_record_count"],
        language=regionales.get("language"),
        currency_code=regionales.get("currency_code"),
        currency_symbol=regionales.get("currency_symbol"),
        country_phone_code=regionales.get("country_phone_code"),
        timezone=regionales.get("timezone"),
        country=regionales.get("country"),
    )


@router.get("/me", response_model=UsuarioOut)
async def me(usuario: dict = Depends(get_current_user)) -> UsuarioOut:
    """Devuelve el perfil del usuario autenticado."""
    data = doc_to_api(usuario) or {}
    role = rol_efectivo(usuario)
    tienda_id = str(
        usuario.get("tienda_id")
        or usuario.get("store_id")
        or DEFAULT_TENANT_ID
    )
    business_mode = None
    regional = {}
    sub = {
        "subscription_status": "lifetime",
        "free_item_limit": 10,
        "subscription_expires_at": None,
        "subscription_record_count": 0,
    }
    if role != "superadmin":
        tienda = {}
        if ObjectId.is_valid(tienda_id):
            tienda = (
                await get_db().negocios.find_one(
                    {"_id": ObjectId(tienda_id)},
                    {"business_mode": 1, "country": 1, "language": 1,
                     "currency_code": 1, "currency_symbol": 1,
                     "country_phone_code": 1, "timezone": 1,
                     "subscription_status": 1, "free_item_limit": 1,
                     "subscription_expires_at": 1},
                )
                or {}
            )
        sub = await datos_suscripcion(tienda, tienda_id)
        business_mode = _modo_sesion(usuario, role, tienda)
        regional = regionales_de_tienda(tienda)
    return UsuarioOut(
        id=data["id"],
        username=data["username"],
        nombre_tienda=data.get("nombre_tienda", "Mi Tienda"),
        rol=data.get("rol", "vendedor"),
        tienda_id=data.get("tienda_id"),
        role=role,
        store_id=tienda_id,
        employee_name=nombre_empleado(usuario),
        business_mode=business_mode,
        subscription_status=sub["subscription_status"],
        free_item_limit=sub["free_item_limit"],
        subscription_expires_at=sub["subscription_expires_at"],
        subscription_record_count=sub["subscription_record_count"],
        language=regional.get("language"),
        currency_code=regional.get("currency_code"),
        currency_symbol=regional.get("currency_symbol"),
        country_phone_code=regional.get("country_phone_code"),
        timezone=regional.get("timezone"),
        country=regional.get("country"),
        creado_en=data.get("creado_en"),
    )

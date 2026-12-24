"""Dependencias compartidas de FastAPI (autenticación JWT)."""

from __future__ import annotations

from typing import Any, Optional

from bson import ObjectId
from fastapi import Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .database import DEFAULT_TENANT_ID, get_db
from .security import decode_access_token
from .suscripciones import check_store_write_access

bearer_scheme = HTTPBearer(
    auto_error=False,
    description="Token JWT obtenido en POST /api/v1/auth/login",
)


MODOS_NEGOCIO = {"retail", "food", "livestock", "hardware"}


def _claims_sesion(request: Request) -> dict[str, Any]:
    """Claims del JWT ya verificado por ``get_current_user``."""
    claims = getattr(request.state, "jwt_claims", None)
    return claims if isinstance(claims, dict) else {}


def _store_id_sesion(request: Request, usuario: dict[str, Any]) -> Optional[str]:
    """store_id del JWT (fuente firmada) con respaldo en el usuario."""
    claims = _claims_sesion(request)
    del_token = str(
        claims.get("store_id") or claims.get("tienda_id") or ""
    ).strip()
    if ObjectId.is_valid(del_token):
        return del_token
    del_usuario = str(
        usuario.get("tienda_id") or usuario.get("store_id") or ""
    ).strip()
    if ObjectId.is_valid(del_usuario):
        return del_usuario
    return None


def _modo_previsto(request: Request) -> Optional[str]:
    """Giro de vista previa firmado implícitamente por el rol verificado.

    Sólo un superadmin autenticado puede previsualizar otro giro. El cliente
    manda la cabecera ``X-MaLife-Preview-Mode``; para cualquier otro rol se
    ignora por completo. Así la vista previa de Ferretería puede crear
    anaqueles reales etiquetados con su ``business_mode`` sin mezclar datos
    del giro real de la tienda.
    """
    usuario = getattr(request.state, "usuario_actual", None)
    if not isinstance(usuario, dict):
        return None
    if rol_efectivo(usuario) != "superadmin":
        return None
    modo = str(
        request.headers.get("x-malife-preview-mode") or ""
    ).strip().lower()
    return modo if modo in MODOS_NEGOCIO else None


async def _modo_sesion(
    request: Request, tienda_id: Optional[str]
) -> str:
    """Giro actual: vista previa (sólo superadmin), BD y claim JWT."""
    previsto = _modo_previsto(request)
    if previsto:
        return previsto
    if tienda_id and ObjectId.is_valid(tienda_id):
        tienda = await get_db().negocios.find_one(
            {"_id": ObjectId(tienda_id)}, {"business_mode": 1}
        )
        if tienda is not None:
            modo = str(tienda.get("business_mode") or "retail").strip().lower()
            if modo in MODOS_NEGOCIO:
                return modo
    claims = _claims_sesion(request)
    del_token = str(claims.get("business_mode") or "").strip().lower()
    if del_token in MODOS_NEGOCIO:
        return del_token
    return "retail"


def _credentials_error(detail: str = "Credenciales inválidas o token expirado") -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail=detail,
        headers={"WWW-Authenticate": "Bearer"},
    )


async def get_current_user(
    request: Request,
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
) -> dict[str, Any]:
    """Valida el bearer token y devuelve el documento del usuario."""
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise _credentials_error("Falta el token de autenticación")

    payload = decode_access_token(credentials.credentials)
    if payload is None:
        raise _credentials_error()
    request.state.jwt_claims = payload

    user_id = payload.get("sub", "")
    if not ObjectId.is_valid(user_id):
        raise _credentials_error()

    usuario = await get_db().usuarios.find_one({"_id": ObjectId(user_id)})
    if usuario is None:
        raise _credentials_error("El usuario ya no existe")
    if usuario.get("active") is False:
        raise _credentials_error(
            "Tu cuenta está desactivada. Pide al dueño que la active."
        )
    request.state.usuario_actual = usuario

    # Estado de la tienda (suspender ≠ borrar): se aplica en cada petición.
    if rol_efectivo(usuario) != "superadmin":
        tienda_id = str(usuario.get("tienda_id") or usuario.get("store_id") or "")
        if ObjectId.is_valid(tienda_id):
            tienda = await get_db().negocios.find_one(
                {"_id": ObjectId(tienda_id)}, {"status": 1}
            )
            estado = str((tienda or {}).get("status") or "active")
            if estado == "suspended":
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=(
                        "Tu cuenta está suspendida temporalmente. "
                        "Contacta a soporte."
                    ),
                )
            if (
                estado == "read_only"
                and request.method not in ("GET", "HEAD", "OPTIONS")
                and not request.url.path.startswith("/api/v1/backup")
            ):
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=(
                        "Solo lectura (no se puede cobrar). "
                        "Contacta a soporte."
                    ),
                )

    # Suscripción: vista previa/vencido en solo lectura; active y lifetime
    # mantienen escritura. El rol sale del usuario verificado.
    await check_store_write_access(
        usuario, request, rol_efectivo(usuario)
    )
    return usuario


ROLES_OWNER = {"owner", "admin", "dueno", "dueño", "propietario"}
ROLES_CASHIER = {"cashier", "cajero", "vendedor", "empleado", "employee"}


def rol_efectivo(usuario: dict[str, Any]) -> str:
    """Devuelve 'owner' o 'cashier'.

    Las cuentas existentes (sin `role`) se tratan como dueño para no romper
    el acceso actual.
    """
    role = str(usuario.get("role") or "").strip().lower()
    rol = str(usuario.get("rol") or "").strip().lower()
    if role in ("superadmin", "super_admin") or rol in (
        "superadmin",
        "super_admin",
    ):
        return "superadmin"
    if role == "owner" or role in ROLES_OWNER:
        return "owner"
    if role == "cashier" or role in ROLES_CASHIER:
        return "cashier"
    rol = str(usuario.get("rol") or "").strip().lower()
    if rol in ROLES_OWNER:
        return "owner"
    if rol in ROLES_CASHIER:
        return "cashier"
    return "owner"


def nombre_empleado(usuario: dict[str, Any]) -> str:
    """Nombre visible: 'Dueño', 'Super Admin' o el nombre del cajero."""
    if rol_efectivo(usuario) == "superadmin":
        return "Super Admin"
    if rol_efectivo(usuario) == "owner":
        return "Dueño"
    return str(
        usuario.get("display_name")
        or usuario.get("username")
        or "Empleado"
    )


def identidad_usuario(usuario: dict[str, Any]) -> tuple[str, str]:
    """(nombre, rol) para auditoría `created_by`."""
    return nombre_empleado(usuario), rol_efectivo(usuario)


async def require_owner(
    usuario: dict[str, Any] = Depends(get_current_user),
) -> dict[str, Any]:
    """Restringe la ruta al dueño de la tienda (403 para cajeros)."""
    if rol_efectivo(usuario) != "owner":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Solo el dueño puede acceder a esta sección",
        )
    return usuario


async def require_owner_o_superadmin(
    usuario: dict[str, Any] = Depends(get_current_user),
) -> dict[str, Any]:
    """Permite al dueño de la tienda o al super administrador."""
    if rol_efectivo(usuario) not in ("owner", "superadmin"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Solo el dueño puede acceder a esta sección",
        )
    return usuario


async def require_superadmin(
    usuario: dict[str, Any] = Depends(get_current_user),
) -> dict[str, Any]:
    """Restringe la ruta al super administrador (403 para el resto)."""
    if rol_efectivo(usuario) != "superadmin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Solo el super administrador puede acceder a esta sección",
        )
    return usuario


def require_modo(*modos: str):
    """Restringe la ruta a los modos indicados (403 si no coincide)."""

    async def _dep(
        request: Request,
        usuario: dict[str, Any] = Depends(get_current_user),
    ) -> dict[str, Any]:
        tienda_id = _store_id_sesion(request, usuario)
        modo = await _modo_sesion(request, tienda_id)
        if modo not in modos:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=(
                    "Este módulo no está disponible para tu tipo de negocio."
                ),
            )
        return usuario

    return _dep


async def require_modo_retail(
    request: Request,
    usuario: dict[str, Any] = Depends(get_current_user),
) -> dict[str, Any]:
    """El fiado / deudores solo existe en Modo Tienda (retail)."""
    tienda_id = _store_id_sesion(request, usuario)
    modo = await _modo_sesion(request, tienda_id)
    if modo != "retail":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=(
                "El fiado / deudores solo está disponible en Modo Tienda."
            ),
        )
    return usuario


async def get_current_tienda(
    request: Request,
    usuario: dict[str, Any] = Depends(get_current_user),
) -> str:
    """Devuelve el negocio de la sesión (store_id firmado en el JWT).

    Aísla inventario, facturas, cortes y movimientos entre perfiles de negocio.
    """
    return _store_id_sesion(request, usuario) or DEFAULT_TENANT_ID


async def get_current_modo(
    request: Request,
    tienda_id: str = Depends(get_current_tienda),
) -> str:
    """Giro vigente de la tienda autenticada (nunca viene del body cliente)."""
    return await _modo_sesion(request, tienda_id)


def filtro_modo(tienda_id: str, modo: str) -> dict[str, Any]:
    """Filtro de MongoDB por tienda y modo.

    Los registros antiguos sin `business_mode` cuentan únicamente en retail.
    """
    if modo == "retail":
        return {
            "tienda_id": tienda_id,
            "$or": [
                {"business_mode": "retail"},
                {"business_mode": {"$exists": False}},
            ],
        }
    return {"tienda_id": tienda_id, "business_mode": modo}


def object_id_or_400(value: str) -> ObjectId:
    """Convierte un id de Mongo en ObjectId o responde 400."""
    if not ObjectId.is_valid(value):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El identificador proporcionado no es válido",
        )
    return ObjectId(value)

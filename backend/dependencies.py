"""Dependencias compartidas de FastAPI (autenticación JWT)."""

from __future__ import annotations

from typing import Any

from bson import ObjectId
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .database import DEFAULT_TENANT_ID, get_db
from .security import decode_access_token

bearer_scheme = HTTPBearer(
    auto_error=False,
    description="Token JWT obtenido en POST /api/v1/auth/login",
)


def _credentials_error(detail: str = "Credenciales inválidas o token expirado") -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail=detail,
        headers={"WWW-Authenticate": "Bearer"},
    )


async def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
) -> dict[str, Any]:
    """Valida el bearer token y devuelve el documento del usuario."""
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise _credentials_error("Falta el token de autenticación")

    payload = decode_access_token(credentials.credentials)
    if payload is None:
        raise _credentials_error()

    user_id = payload.get("sub", "")
    if not ObjectId.is_valid(user_id):
        raise _credentials_error()

    usuario = await get_db().usuarios.find_one({"_id": ObjectId(user_id)})
    if usuario is None:
        raise _credentials_error("El usuario ya no existe")
    return usuario


async def get_current_tienda(
    usuario: dict[str, Any] = Depends(get_current_user),
) -> str:
    """Devuelve el identificador del negocio del usuario autenticado.

    Aísla inventario, facturas, cortes y movimientos entre perfiles de negocio.
    """
    tienda_id = str(usuario.get("tienda_id") or "").strip()
    return tienda_id or DEFAULT_TENANT_ID


def object_id_or_400(value: str) -> ObjectId:
    """Convierte un id de Mongo en ObjectId o responde 400."""
    if not ObjectId.is_valid(value):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El identificador proporcionado no es válido",
        )
    return ObjectId(value)

"""Hashing de contraseñas y emisión/validación de tokens JWT."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Any, Optional

import jwt
from passlib.context import CryptContext

from . import config

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")


def _bcrypt_safe(password: str) -> str:
    """bcrypt solo admite 72 bytes; truncamos sin romper UTF-8."""
    raw = (password or "").encode("utf-8")[:72]
    return raw.decode("utf-8", errors="ignore")


def hash_password(password: str) -> str:
    """Genera el hash bcrypt de una contraseña en texto plano."""
    if not password:
        raise ValueError("La contraseña no puede estar vacía")
    return pwd_context.hash(_bcrypt_safe(password))


def verify_password(plain_password: str, password_hash: str) -> bool:
    """Verifica una contraseña contra su hash, sin lanzar excepciones."""
    if not plain_password or not password_hash:
        return False
    try:
        return pwd_context.verify(_bcrypt_safe(plain_password), password_hash)
    except (ValueError, TypeError):
        return False


def create_access_token(
    *,
    user_id: str,
    username: str,
    rol: str,
    tienda: str,
    tienda_id: Optional[str] = None,
    role: Optional[str] = None,
    employee_name: Optional[str] = None,
    business_mode: Optional[str] = None,
) -> str:
    """Crea un JWT HS256 firmado con la SECRET_KEY configurada."""
    now = datetime.now(timezone.utc)
    payload: dict[str, Any] = {
        "sub": user_id,
        "username": username,
        "rol": rol,
        "tienda": tienda,
        "iat": now,
        "exp": now + timedelta(minutes=config.TOKEN_EXPIRE_MINUTES),
    }
    if tienda_id:
        payload["tienda_id"] = tienda_id
        payload["store_id"] = tienda_id
    if role:
        payload["role"] = role
    if employee_name:
        payload["employee_name"] = employee_name
    modo = str(business_mode or "").strip().lower()
    if modo in ("retail", "food", "livestock", "hardware"):
        payload["business_mode"] = modo
    return jwt.encode(payload, config.SECRET_KEY, algorithm=config.JWT_ALGORITHM)


def decode_access_token(token: str) -> Optional[dict[str, Any]]:
    """Devuelve el payload del token o ``None`` si es inválido/expirado."""
    try:
        payload = jwt.decode(
            token,
            config.SECRET_KEY,
            algorithms=[config.JWT_ALGORITHM],
            options={"require": ["exp", "sub"]},
        )
    except jwt.PyJWTError:
        return None
    if not payload.get("sub"):
        return None
    return payload

"""Rutas de autenticación."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, status

from ..database import get_db
from ..dependencies import get_current_user
from ..models import LoginRequest, TokenResponse, UsuarioOut
from ..security import create_access_token, verify_password
from ..serializers import doc_to_api

router = APIRouter(prefix="/auth", tags=["Autenticación"])


@router.post("/login", response_model=TokenResponse)
async def login(credentials: LoginRequest) -> TokenResponse:
    """Valida usuario/contraseña y entrega un JWT para consumir la API."""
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

    tienda = usuario.get("nombre_tienda") or "Mi Tienda"
    token = create_access_token(
        user_id=str(usuario["_id"]),
        username=usuario["username"],
        rol=usuario.get("rol", "vendedor"),
        tienda=tienda,
    )
    return TokenResponse(access_token=token, token_type="bearer", tienda=tienda)


@router.get("/me", response_model=UsuarioOut)
async def me(usuario: dict = Depends(get_current_user)) -> UsuarioOut:
    """Devuelve el perfil del usuario autenticado."""
    data = doc_to_api(usuario) or {}
    return UsuarioOut(
        id=data["id"],
        username=data["username"],
        nombre_tienda=data.get("nombre_tienda", "Mi Tienda"),
        rol=data.get("rol", "vendedor"),
        creado_en=data.get("creado_en"),
    )

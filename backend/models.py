"""Modelos Pydantic de entrada/salida de la API."""

from __future__ import annotations

from datetime import datetime
from typing import Dict, Optional, Union

from pydantic import BaseModel, ConfigDict, Field, field_validator

Especificaciones = Union[str, Dict[str, str]]


# ---------------------------------------------------------------------------
# Autenticación
# ---------------------------------------------------------------------------
class LoginRequest(BaseModel):
    username: str = Field(min_length=1, max_length=60)
    password: str = Field(min_length=1, max_length=200)

    @field_validator("username")
    @classmethod
    def _username_limpio(cls, value: str) -> str:
        return value.strip().lower()


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    tienda: str


class UsuarioOut(BaseModel):
    id: str
    username: str
    nombre_tienda: str
    rol: str
    creado_en: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Productos
# ---------------------------------------------------------------------------
class ProductoCreate(BaseModel):
    nombre: str = Field(min_length=1, max_length=160)
    codigo_barras: Optional[str] = Field(default=None, max_length=80)
    cantidad: int = Field(default=0, ge=0, le=10_000_000)
    precio_venta: float = Field(ge=0, le=100_000_000)
    categoria: str = Field(default="General", max_length=80)
    especificaciones: Optional[Especificaciones] = None

    @field_validator("nombre")
    @classmethod
    def _nombre_limpio(cls, value: str) -> str:
        value = " ".join(value.split())
        if not value:
            raise ValueError("El nombre no puede estar vacío")
        return value

    @field_validator("codigo_barras")
    @classmethod
    def _codigo_limpio(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        value = value.strip()
        return value or None

    @field_validator("categoria")
    @classmethod
    def _categoria_limpia(cls, value: str) -> str:
        return value.strip() or "General"

    @field_validator("especificaciones", mode="before")
    @classmethod
    def _normalizar_especificaciones(cls, value):
        if value is None:
            return None
        if isinstance(value, dict):
            limpio = {
                str(k).strip(): str(v).strip()
                for k, v in value.items()
                if str(k).strip() and v is not None and str(v).strip()
            }
            return limpio or None
        if isinstance(value, (list, tuple)):
            partes = [str(item).strip() for item in value if str(item).strip()]
            return " · ".join(partes) or None
        texto = str(value).strip()
        return texto or None


class ProductoOut(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    id: str
    nombre: str
    codigo_barras: Optional[str] = None
    cantidad: int
    precio_venta: float
    categoria: str
    especificaciones: Optional[Especificaciones] = None
    actualizado_en: Optional[datetime] = None


class AjusteStock(BaseModel):
    delta: int = Field(ge=-10_000_000, le=10_000_000)

    @field_validator("delta")
    @classmethod
    def _delta_valido(cls, value: int) -> int:
        if value == 0:
            raise ValueError("El delta debe ser distinto de cero")
        return value


class MensajeOut(BaseModel):
    ok: bool = True
    mensaje: str
    id: Optional[str] = None


# ---------------------------------------------------------------------------
# Facturas (fase 2, endpoints base funcionales)
# ---------------------------------------------------------------------------
class FacturaItem(BaseModel):
    producto_id: Optional[str] = Field(default=None, max_length=60)
    nombre: str = Field(min_length=1, max_length=160)
    cantidad: int = Field(ge=1, le=10_000_000)
    precio_unitario: float = Field(ge=0, le=100_000_000)

    @field_validator("nombre")
    @classmethod
    def _nombre_item(cls, value: str) -> str:
        value = " ".join(value.split())
        if not value:
            raise ValueError("El nombre del artículo no puede estar vacío")
        return value


class FacturaCreate(BaseModel):
    items: list[FacturaItem] = Field(min_length=1, max_length=200)


class FacturaOut(BaseModel):
    id: str
    folio: str
    items: list[FacturaItem]
    total: float
    fecha: Optional[datetime] = None
    usuario_id: Optional[str] = None

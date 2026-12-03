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


class RegisterRequest(BaseModel):
    username: str = Field(min_length=3, max_length=60)
    password: str = Field(min_length=6, max_length=200)
    nombre_tienda: str = Field(min_length=2, max_length=120)

    @field_validator("username")
    @classmethod
    def _username_limpio(cls, value: str) -> str:
        limpio = value.strip().lower()
        if not limpio:
            raise ValueError("El usuario no puede estar vacío")
        return limpio

    @field_validator("nombre_tienda")
    @classmethod
    def _nombre_tienda_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre del negocio no puede estar vacío")
        return limpio


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    tienda: str
    tienda_id: Optional[str] = None


class UsuarioOut(BaseModel):
    id: str
    username: str
    nombre_tienda: str
    rol: str
    tienda_id: Optional[str] = None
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


# ---------------------------------------------------------------------------
# Ventas y cortes
# ---------------------------------------------------------------------------
class VentaCobroRequest(BaseModel):
    """Datos del cobro: artículos y efectivo recibido (opcional)."""

    items: list[FacturaItem] = Field(min_length=1, max_length=200)
    monto_recibido: Optional[float] = Field(
        default=None, ge=0, le=100_000_000
    )


class VentaItemOut(FacturaItem):
    subtotal: float


class VentaOut(BaseModel):
    id: str
    folio: str
    items: list[VentaItemOut]
    total: float
    monto_recibido: float
    cambio: float
    fecha: Optional[datetime] = None
    dia_str: str
    semana_iso: str
    mes_str: str
    unidades: int
    usuario_id: Optional[str] = None


class ResumenPeriodoOut(BaseModel):
    total_dinero: float = 0
    numero_ventas: int = 0
    productos_vendidos: int = 0


class DesgloseDiaOut(BaseModel):
    fecha: str
    dia_nombre: str
    total: float = 0


class SemanaResumenOut(ResumenPeriodoOut):
    desglose_por_dia: list[DesgloseDiaOut] = Field(default_factory=list)


class CuentaRecienteOut(BaseModel):
    id: str
    folio: str
    fecha: Optional[datetime] = None
    hora: str
    dia_str: str
    unidades: int
    total: float
    monto_recibido: float
    cambio: float
    items: list[VentaItemOut] = Field(default_factory=list)


class ResumenReportesOut(BaseModel):
    hoy: ResumenPeriodoOut
    semana_actual: SemanaResumenOut
    mes_actual: ResumenPeriodoOut
    ultimas_cuentas: list[CuentaRecienteOut] = Field(default_factory=list)


class HistoricoItemOut(BaseModel):
    periodo: str
    etiqueta: str
    total_dinero: float
    numero_ventas: int
    productos_vendidos: int


class HistoricoOut(BaseModel):
    periodo: str
    elementos: list[HistoricoItemOut] = Field(default_factory=list)

"""Modelos Pydantic de entrada/salida de la API."""

from __future__ import annotations

from datetime import datetime
from typing import Any, Dict, Literal, Optional, Union

from pydantic import (
    AliasChoices,
    BaseModel,
    ConfigDict,
    Field,
    field_validator,
    model_validator,
)

Especificaciones = Union[str, Dict[str, str]]


CATEGORIA_GENERAL = "General / Otros"

# Códigos ISO soportados para configurar la tienda por país.
CountryCode = Literal["MX", "GT", "SV", "HN", "CR", "PA", "NI", "BO", "PY"]


def _normalizar_pais(value: Any) -> Any:
    """Normaliza el código de país antes de validarlo contra ``CountryCode``."""
    if value is None:
        return "MX"
    if isinstance(value, str):
        limpio = value.strip().upper()
        return limpio or "MX"
    return value


class CategoriaCreate(BaseModel):
    """Nueva categoría creada desde la app."""

    nombre: str = Field(alias="name", min_length=1, max_length=80)

    model_config = ConfigDict(populate_by_name=True)

    @field_validator("nombre")
    @classmethod
    def _nombre_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre de la categoría no puede estar vacío")
        return limpio


class CategoriaOut(BaseModel):
    id: str
    nombre: str
    base: bool = False
    creado_en: Optional[datetime] = None


class CategoriaUsoOut(BaseModel):
    """Cuántos registros usan una categoría (productos y platillos)."""

    id: str
    nombre: str
    productos: int = 0
    platillos: int = 0
    total: int = 0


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
    # Obligatorio al registrar: el giro define el módulo de la tienda.
    business_mode: Literal["retail", "food", "livestock", "hardware"]
    # País de la tienda: define moneda, lada, zona y etiquetas. Por defecto MX.
    country: CountryCode = "MX"

    @field_validator("country", mode="before")
    @classmethod
    def _pais_limpio(cls, value: Any) -> Any:
        return _normalizar_pais(value)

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
    role: str = "owner"
    store_id: Optional[str] = None
    employee_name: Optional[str] = None
    business_mode: Optional[str] = None
    subscription_status: Optional[str] = None
    free_item_limit: int = 10
    subscription_expires_at: Optional[datetime] = None
    subscription_record_count: int = 0
    language: Optional[str] = None
    currency_code: Optional[str] = None
    currency_symbol: Optional[str] = None
    country_phone_code: Optional[str] = None
    timezone: Optional[str] = None
    country: Optional[str] = None


class UsuarioOut(BaseModel):
    id: str
    username: str
    nombre_tienda: str
    rol: str
    tienda_id: Optional[str] = None
    role: Optional[str] = None
    store_id: Optional[str] = None
    employee_name: Optional[str] = None
    business_mode: Optional[str] = None
    subscription_status: Optional[str] = None
    free_item_limit: int = 10
    subscription_expires_at: Optional[datetime] = None
    subscription_record_count: int = 0
    language: Optional[str] = None
    currency_code: Optional[str] = None
    currency_symbol: Optional[str] = None
    country_phone_code: Optional[str] = None
    timezone: Optional[str] = None
    country: Optional[str] = None
    creado_en: Optional[datetime] = None


class EmpleadoCreate(BaseModel):
    """Sub-usuario (cajero) dentro de una tienda."""

    name: str = Field(min_length=1, max_length=80)
    username: str = Field(min_length=3, max_length=60)
    password: str = Field(max_length=200)
    role: Literal["cashier"] = "cashier"

    @field_validator("password")
    @classmethod
    def _password_segura(cls, value: str) -> str:
        if len(value) < 8 or len(value.strip()) < 8:
            raise ValueError(
                "La contraseña del empleado debe tener al menos 8 caracteres."
            )
        return value

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre no puede estar vacío")
        return limpio

    @field_validator("username")
    @classmethod
    def _username_limpio(cls, value: str) -> str:
        limpio = value.strip().lower().replace(" ", "_")
        if not limpio:
            raise ValueError("El usuario no puede estar vacío")
        return limpio


class EmpleadoUpdate(BaseModel):
    """Cambios permitidos sobre un empleado (todos opcionales)."""

    name: Optional[str] = Field(default=None, max_length=80)
    username: Optional[str] = Field(default=None, min_length=3, max_length=60)
    password: Optional[str] = Field(default=None, max_length=200)
    active: Optional[bool] = None

    @field_validator("password")
    @classmethod
    def _password_segura(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        if len(value) < 8 or len(value.strip()) < 8:
            raise ValueError(
                "La contraseña del empleado debe tener al menos 8 caracteres."
            )
        return value

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre no puede estar vacío")
        return limpio

    @field_validator("username")
    @classmethod
    def _username_limpio(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        limpio = value.strip().lower().replace(" ", "_")
        if not limpio:
            raise ValueError("El usuario no puede estar vacío")
        return limpio


class EmpleadoOut(BaseModel):
    id: str
    name: str
    username: str
    role: str = "cashier"
    active: bool = True
    store_id: Optional[str] = None
    business_mode: Optional[str] = None
    created_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Productos
# ---------------------------------------------------------------------------
class ProductoCreate(BaseModel):
    nombre: str = Field(min_length=1, max_length=160)
    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    barcode: Optional[str] = Field(
        default=None,
        max_length=80,
        validation_alias=AliasChoices("barcode", "codigo_barras"),
    )
    cantidad: int = Field(default=1, ge=0, le=10_000_000)
    precio_venta: float = Field(default=0.0, ge=0, le=100_000_000)
    categoria: str = Field(default=CATEGORIA_GENERAL, max_length=80)
    especificaciones: Optional[Especificaciones] = None
    is_free_item: bool = False

    # Módulo dueño del producto (separa inventarios). Sin valor = Tienda.
    modulo: Optional[Literal["retail", "food", "livestock", "hardware"]] = None

    # Ferretería (opcionales, no afectan a otras tiendas).
    sku: Optional[str] = Field(default=None, max_length=60)
    brand: Optional[str] = Field(default=None, max_length=80)
    size_spec: Optional[str] = Field(default=None, max_length=80)
    location: Optional[str] = Field(default=None, max_length=120)
    shelf_id: Optional[str] = Field(default=None, max_length=60)
    unit_type: Literal["pza", "metro", "kg", "litro", "caja", "bulto"] = "pza"
    bulk_pack_size: Optional[float] = Field(default=None, ge=0, le=1_000_000)
    supplier: Optional[str] = Field(default=None, max_length=120)
    min_stock: Optional[float] = Field(default=None, ge=0, le=10_000_000)

    @field_validator("nombre")
    @classmethod
    def _nombre_limpio(cls, value: str) -> str:
        value = " ".join(value.split())
        if not value:
            raise ValueError("El nombre no puede estar vacío")
        return value

    @field_validator("barcode", mode="before")
    @classmethod
    def _codigo_limpio(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        if not isinstance(value, str):
            value = str(value)
        value = value.strip()
        return value or None

    @field_validator("categoria")
    @classmethod
    def _categoria_limpia(cls, value: str) -> str:
        return value.strip() or CATEGORIA_GENERAL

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
    duplicate: bool = False
    model_config = ConfigDict(populate_by_name=True)

    id: str
    nombre: str
    barcode: Optional[str] = None
    cantidad: float
    precio_venta: float
    categoria: str
    especificaciones: Optional[Especificaciones] = None
    needs_completion: bool = False
    is_free_item: bool = False
    modulo: Optional[str] = None
    sku: Optional[str] = None
    brand: Optional[str] = None
    size_spec: Optional[str] = None
    location: Optional[str] = None
    shelf_id: Optional[str] = None
    unit_type: str = "pza"
    bulk_pack_size: Optional[float] = None
    supplier: Optional[str] = None
    min_stock: Optional[float] = None
    actualizado_en: Optional[datetime] = None


class ProductoExpressRequest(BaseModel):
    """Alta rápida: solo código de barras y nombre.

    Acepta ``{"barcode": ..., "name": ...}`` y también los nombres en español.
    """

    model_config = ConfigDict(populate_by_name=True)

    barcode: str = Field(
        min_length=1,
        max_length=80,
        validation_alias=AliasChoices("barcode", "codigo_barras"),
    )
    nombre: str = Field(alias="name", min_length=1, max_length=160)
    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    modulo: Optional[Literal["retail", "food", "livestock", "hardware"]] = None
    especificaciones: str = Field(default="", alias="specifications", max_length=500)
    categoria: Optional[str] = Field(
        default=None, alias="category", max_length=80
    )

    @field_validator("barcode", mode="before")
    @classmethod
    def _codigo_limpio(cls, value: Any) -> str:
        if value is None:
            raise ValueError("El código de barras no puede estar vacío")
        if not isinstance(value, str):
            value = str(value)
        value = value.strip()
        if not value:
            raise ValueError("El código de barras no puede estar vacío")
        return value

    @field_validator("nombre")
    @classmethod
    def _nombre_limpio(cls, value: str) -> str:
        value = " ".join(value.split())
        if not value:
            raise ValueError("El nombre no puede estar vacío")
        return value


class ProductoExpressOut(ProductoOut):
    """Producto devuelto por el alta rápida, con la acción aplicada."""

    action: Literal["created", "incremented"]


class ProductoUpdate(BaseModel):
    """Edición completa de un producto (todos los campos son opcionales).

    Acepta ``name``, ``barcode``, ``price``, ``quantity`` y ``specifications``
    además de los nombres en español.
    """

    model_config = ConfigDict(populate_by_name=True)

    nombre: Optional[str] = Field(
        default=None, alias="name", min_length=1, max_length=160
    )
    barcode: Optional[str] = Field(
        default=None,
        max_length=80,
        validation_alias=AliasChoices("barcode", "codigo_barras"),
    )
    precio_venta: Optional[float] = Field(
        default=None, alias="price", ge=0, le=100_000_000
    )
    cantidad: Optional[int] = Field(
        default=None, alias="quantity", ge=0, le=10_000_000
    )
    especificaciones: Optional[Especificaciones] = Field(
        default=None, alias="specifications"
    )
    categoria: Optional[str] = Field(
        default=None, alias="category", max_length=80
    )
    is_free_item: Optional[bool] = Field(default=None, alias="isFreeItem")
    modulo: Optional[Literal["retail", "food", "livestock", "hardware"]] = None
    sku: Optional[str] = Field(default=None, max_length=60)
    brand: Optional[str] = Field(default=None, max_length=80)
    size_spec: Optional[str] = Field(default=None, max_length=80)
    location: Optional[str] = Field(default=None, max_length=120)
    shelf_id: Optional[str] = Field(default=None, max_length=60)
    unit_type: Optional[
        Literal["pza", "metro", "kg", "litro", "caja", "bulto"]
    ] = None
    bulk_pack_size: Optional[float] = Field(default=None, ge=0, le=1_000_000)
    supplier: Optional[str] = Field(default=None, max_length=120)
    min_stock: Optional[float] = Field(default=None, ge=0, le=10_000_000)

    @field_validator("nombre")
    @classmethod
    def _nombre_limpio(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        value = " ".join(value.split())
        if not value:
            raise ValueError("El nombre no puede estar vacío")
        return value

    @field_validator("barcode", mode="before")
    @classmethod
    def _codigo_limpio(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        if not isinstance(value, str):
            value = str(value)
        return value.strip() or None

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


class CategoriaEliminadaOut(MensajeOut):
    """Resultado de eliminar una categoría y reasignar sus productos."""

    productos_reasignados: int = 0


# ---------------------------------------------------------------------------
# Facturas (fase 2, endpoints base funcionales)
# ---------------------------------------------------------------------------
class Deduccion(BaseModel):
    """Resta aplicada a la cuenta (envase, descuento, devolución, etc.).

    Acepta ``{"reason": ..., "amount": ...}`` y también ``motivo``/``monto``.
    """

    model_config = ConfigDict(populate_by_name=True)

    motivo: str = Field(default="Descuento", alias="reason", max_length=120)
    monto: float = Field(alias="amount", gt=0, le=100_000_000)

    @field_validator("motivo")
    @classmethod
    def _motivo_limpio(cls, value: str) -> str:
        return " ".join(value.split()) or "Descuento"


class FacturaItem(BaseModel):
    producto_id: Optional[str] = Field(default=None, max_length=60)
    nombre: str = Field(min_length=1, max_length=160)
    cantidad: int = Field(ge=1, le=10_000_000)
    precio_unitario: float = Field(ge=0, le=100_000_000)

    barcode: Optional[str] = Field(
        default=None,
        max_length=80,
        validation_alias=AliasChoices("barcode", "codigo_barras"),
    )

    @field_validator("barcode", mode="before")
    @classmethod
    def _codigo_limpio(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        if not isinstance(value, str):
            value = str(value)
        return value.strip() or None

    # Producto libre / a granel: no se descuenta inventario ni se exige código.
    is_free_item: bool = Field(
        default=False,
        alias="isFreeItem",
        serialization_alias="is_free_item",
    )
    peso_kg: Optional[float] = Field(
        default=None,
        alias="pesoKg",
        serialization_alias="peso_kg",
        ge=0,
        le=1_000_000,
    )

    model_config = ConfigDict(populate_by_name=True)

    @field_validator("nombre")
    @classmethod
    def _nombre_item(cls, value: str) -> str:
        value = " ".join(value.split())
        if not value:
            raise ValueError("El nombre del artículo no puede estar vacío")
        return value


class FacturaCreate(BaseModel):
    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    items: list[FacturaItem] = Field(min_length=1, max_length=200)
    deductions: list[Deduccion] = Field(default_factory=list, max_length=50)


class FacturaOut(BaseModel):
    duplicate: bool = False
    id: str
    folio: str
    items: list[FacturaItem]
    subtotal: float = 0
    deductions: list[Deduccion] = Field(default_factory=list)
    total: float
    fecha: Optional[datetime] = None
    usuario_id: Optional[str] = None


# ---------------------------------------------------------------------------
# Ventas y cortes
# ---------------------------------------------------------------------------
class VentaCobroRequest(BaseModel):
    """Datos del cobro: artículos, restas aplicadas y efectivo recibido."""

    items: list[FacturaItem] = Field(min_length=1, max_length=200)
    deductions: list[Deduccion] = Field(default_factory=list, max_length=50)
    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    monto_recibido: Optional[float] = Field(
        default=None, ge=0, le=100_000_000
    )
    # Cómo se capturó la venta: búsqueda, escáner o combinación.
    entry_method: Literal["search", "scanner", "mixed"] = Field(
        default="scanner",
        validation_alias=AliasChoices("entry_method", "entryMethod"),
    )


class VentaItemOut(FacturaItem):
    subtotal: float


class VentaOut(BaseModel):
    duplicate: bool = False
    id: str
    folio: str
    items: list[VentaItemOut]
    subtotal: float = 0
    deductions: list[Deduccion] = Field(default_factory=list)
    total: float
    monto_recibido: float
    cambio: float
    fecha: Optional[datetime] = None
    dia_str: str
    semana_iso: str
    mes_str: str
    unidades: int
    usuario_id: Optional[str] = None
    entry_method: str = "scanner"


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
    subtotal: float = 0
    deductions: list[Deduccion] = Field(default_factory=list)
    total: float
    monto_recibido: float
    cambio: float
    created_by: Optional[str] = None
    created_by_role: Optional[str] = None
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


# ---------------------------------------------------------------------------
# Fiado / Deudores
# ---------------------------------------------------------------------------
class DeudorItem(BaseModel):
    """Renglón de lo que se llevó un deudor."""

    model_config = ConfigDict(populate_by_name=True)

    nombre: str = Field(alias="name", min_length=1, max_length=200)
    cantidad: int = Field(default=1, alias="quantity", ge=1, le=1_000_000)
    precio: float = Field(default=0.0, alias="price", ge=0, le=100_000_000)

    @field_validator("nombre")
    @classmethod
    def _nombre_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre del artículo no puede estar vacío")
        return limpio


class DeudorCreate(BaseModel):
    """Nueva cuenta de fiado (o suma a una existente con el mismo nombre)."""

    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    name: str = Field(min_length=1, max_length=120)
    reason: Optional[str] = Field(default=None, max_length=300)
    telefono: Optional[str] = Field(default=None, max_length=40)
    items: list[DeudorItem] = Field(default_factory=list, max_length=100)
    total_debt: Optional[float] = Field(default=None, ge=0, le=100_000_000)

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre de la persona no puede estar vacío")
        return limpio

    @field_validator("reason")
    @classmethod
    def _reason_limpio(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        return " ".join(value.split()) or None


class DeudorCargo(BaseModel):
    """Más productos o monto extra para una cuenta de fiado existente."""

    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    items: list[DeudorItem] = Field(default_factory=list, max_length=100)
    amount: Optional[float] = Field(default=None, ge=0, le=100_000_000)
    reason: Optional[str] = Field(default=None, max_length=300)


class DeudorPago(BaseModel):
    """Abono o liquidación de una cuenta de fiado."""

    model_config = ConfigDict(populate_by_name=True)

    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    amount: float = Field(gt=0, le=100_000_000)
    registrar_en_corte: bool = Field(default=False, alias="registrarEnCorte")


class DeudorPagoOut(BaseModel):
    duplicate: bool = False
    status: Literal["partial", "paid_off"]
    abonado: float
    remaining: float
    debtor: Optional["DeudorOut"] = None

    model_config = ConfigDict(populate_by_name=True)


class DeudorOut(BaseModel):
    duplicate: bool = False
    id: str
    name: str
    reason: Optional[str] = None
    items: list[DeudorItem] = Field(default_factory=list)
    total_debt: float = 0
    payments: list[dict] = Field(default_factory=list)
    created_by: Optional[str] = None
    created_by_role: Optional[str] = None
    ultimo_movimiento_por: Optional[str] = None
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


class DeudorListOut(BaseModel):
    debtors: list[DeudorOut] = Field(default_factory=list)
    grand_total: float = 0


# ---------------------------------------------------------------------------
# Importes (envases retornables) y Encargos
# ---------------------------------------------------------------------------
class DepositoCreate(BaseModel):
    """Envase que se deja o se presta y el dinero a regresar."""

    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    name: str = Field(min_length=1, max_length=120)
    bottles_count: int = Field(default=1, ge=1, le=100_000)
    is_borrowed: bool = False
    refund_amount: float = Field(default=0, ge=0, le=100_000_000)

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre de la persona no puede estar vacío")
        return limpio


class DepositoOut(BaseModel):
    duplicate: bool = False
    id: str
    name: str
    bottles_count: int
    is_borrowed: bool
    refund_amount: float
    created_at: Optional[datetime] = None


class EncargoCreate(BaseModel):
    """Pedido especial que deja una persona."""

    client_tx_id: Optional[str] = Field(default=None, max_length=80)
    name: str = Field(min_length=1, max_length=120)
    description: str = Field(min_length=1, max_length=1000)

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre de la persona no puede estar vacío")
        return limpio

    @field_validator("description")
    @classmethod
    def _descripcion_limpia(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("La descripción del encargo no puede estar vacía")
        return limpio


class EncargoOut(BaseModel):
    duplicate: bool = False
    id: str
    name: str
    description: str
    created_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Sincronización offline en lote
# ---------------------------------------------------------------------------
class SyncOperation(BaseModel):
    """Una operación capturada en el teléfono mientras no había conexión."""

    client_tx_id: str = Field(min_length=3, max_length=80)
    type: str = Field(min_length=3, max_length=60)
    payload: dict = Field(default_factory=dict)


class SyncBatchRequest(BaseModel):
    operations: list[SyncOperation] = Field(min_length=1, max_length=50)


class SyncOperationResult(BaseModel):
    client_tx_id: str
    type: str
    status: Literal["ok", "duplicate", "error"]
    detail: Optional[str] = None
    data: Optional[dict] = None


class SyncBatchOut(BaseModel):
    results: list[SyncOperationResult] = Field(default_factory=list)
    ok: int = 0
    duplicates: int = 0
    errors: int = 0


# ---------------------------------------------------------------------------
# Panel de Super Administrador
# ---------------------------------------------------------------------------
class AdminTiendaOut(BaseModel):
    id: str
    nombre: str
    status: str = "active"
    plan: str = "pilot"
    payment_status: str = "pending"
    paid_until: Optional[datetime] = None
    last_sale_at: Optional[datetime] = None
    last_sync_at: Optional[datetime] = None
    productos: int = 0
    ventas: int = 0
    usuarios: int = 0
    business_mode: str = "retail"
    country: str = "MX"
    creado_en: Optional[datetime] = None


class AdminDetalleTiendaOut(AdminTiendaOut):
    owner_username: Optional[str] = None
    owner_name: Optional[str] = None


class AdminSuscripcionOut(BaseModel):
    id: str
    store_id: Optional[str] = None
    name: Optional[str] = None
    nombre: str
    business_mode: str = "retail"
    subscription_status: str = "lifetime"
    subscription_expires_at: Optional[datetime] = None
    days_remaining: Optional[int] = None
    free_item_limit: int = 10
    record_count: int = 0
    last_payment_at: Optional[datetime] = None
    last_payment_notes: Optional[str] = None


class AdminPlanAccion(BaseModel):
    """Días a sumar o "lifetime" para activar/renovar una suscripción."""

    days: int | Literal["lifetime"] = 30
    notes: Optional[str] = Field(default=None, max_length=200)

    @field_validator("days")
    @classmethod
    def _dias_validos(cls, value: int | str) -> int | str:
        if isinstance(value, int) and not (1 <= value <= 3650):
            raise ValueError("Los días deben estar entre 1 y 3650")
        return value


class AdminEstadoUpdate(BaseModel):
    status: Literal["active", "suspended", "read_only"]


class AdminModoUpdate(BaseModel):
    business_mode: Literal["retail", "food", "livestock", "hardware"]


class AdminCountryUpdate(BaseModel):
    country: CountryCode

    @field_validator("country", mode="before")
    @classmethod
    def _pais_limpio(cls, value: Any) -> Any:
        return _normalizar_pais(value)


class AdminPlanUpdate(BaseModel):
    plan: Literal["pilot", "monthly", "annual"]
    payment_status: Optional[Literal["paid", "pending", "overdue"]] = None
    paid_until: Optional[datetime] = None

    @field_validator("payment_status", mode="before")
    @classmethod
    def _pago_normalizado(cls, value: Any) -> Any:
        """Acepta los equivalentes en español que usa la interfaz."""
        if isinstance(value, str):
            alias = {
                "pagado": "paid",
                "pendiente": "pending",
                "vencido": "overdue",
            }
            return alias.get(value.strip().lower(), value)
        return value


class AdminResetAccess(BaseModel):
    new_password: Optional[str] = Field(
        default=None, min_length=6, max_length=200
    )
    employee_id: Optional[str] = None
    active: Optional[bool] = None


class AdminAuditoriaOut(BaseModel):
    id: str
    store_id: Optional[str] = None
    store_name: Optional[str] = None
    actor_name: Optional[str] = None
    actor_role: Optional[str] = None
    action: str
    details: Optional[dict] = None
    created_at: Optional[datetime] = None


class AdminErrorOut(BaseModel):
    id: str
    mensaje: str
    ruta: Optional[str] = None
    metodo: Optional[str] = None
    detalle: Optional[str] = None
    created_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Modo Comida: menú y cuentas abiertas
# ---------------------------------------------------------------------------
class MenuItemCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    category: str = Field(default="General", max_length=60)
    price: float = Field(default=0, ge=0, le=100_000_000)
    cost: float = Field(default=0, ge=0, le=100_000_000)
    available: bool = True
    modifier_groups: list[dict] = Field(default_factory=list, max_length=20)

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El nombre no puede estar vacío")
        return limpio


class MenuItemUpdate(BaseModel):
    name: Optional[str] = Field(default=None, max_length=120)
    category: Optional[str] = Field(default=None, max_length=60)
    price: Optional[float] = Field(default=None, ge=0, le=100_000_000)
    cost: Optional[float] = Field(default=None, ge=0, le=100_000_000)
    available: Optional[bool] = None
    modifier_groups: Optional[list[dict]] = None


class MenuItemOut(BaseModel):
    id: str
    name: str
    category: str = "General"
    price: float = 0
    cost: float = 0
    available: bool = True
    modifier_groups: list[dict] = Field(default_factory=list)
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


class PedidoItem(BaseModel):
    """Platillo dentro de una cuenta abierta."""

    name: str = Field(min_length=1, max_length=160)
    quantity: int = Field(default=1, ge=1, le=100_000)
    price: float = Field(default=0, ge=0, le=100_000_000)
    modifiers: list[str] = Field(default_factory=list, max_length=30)
    notes: str = Field(default="", max_length=300)

    @field_validator("name")
    @classmethod
    def _name_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("El platillo no puede estar vacío")
        return limpio


class OpenOrderCreate(BaseModel):
    order_type: Literal["table", "takeout", "delivery"] = "table"
    label: str = Field(min_length=1, max_length=80)
    customer_name: Optional[str] = Field(default=None, max_length=120)
    customer_phone: Optional[str] = Field(default=None, max_length=40)
    address: Optional[str] = Field(default=None, max_length=300)
    pickup_time: Optional[str] = Field(default=None, max_length=60)
    items: list[PedidoItem] = Field(min_length=1, max_length=200)

    @field_validator("label")
    @classmethod
    def _label_limpio(cls, value: str) -> str:
        limpio = " ".join(value.split())
        if not limpio:
            raise ValueError("La etiqueta no puede estar vacía")
        return limpio


class OpenOrderUpdate(BaseModel):
    label: Optional[str] = Field(default=None, max_length=80)
    customer_name: Optional[str] = Field(default=None, max_length=120)
    customer_phone: Optional[str] = Field(default=None, max_length=40)
    address: Optional[str] = Field(default=None, max_length=300)
    pickup_time: Optional[str] = Field(default=None, max_length=60)
    items: Optional[list[PedidoItem]] = None
    kitchen_status: Optional[
        Literal["pending", "preparing", "ready", "served"]
    ] = None


class OpenOrderOut(BaseModel):
    id: str
    order_type: str
    label: str
    customer_name: Optional[str] = None
    customer_phone: Optional[str] = None
    address: Optional[str] = None
    pickup_time: Optional[str] = None
    items: list[PedidoItem] = Field(default_factory=list)
    kitchen_status: str = "pending"
    subtotal: float = 0
    total: float = 0
    created_by: Optional[str] = None
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None
    cobrada: bool = False


class CheckoutPedido(BaseModel):
    monto_recibido: Optional[float] = Field(
        default=None, ge=0, le=100_000_000
    )


class CheckoutPedidoOut(BaseModel):
    status: str = "paid"
    order_id: str
    invoice_id: str
    folio: str
    total: float
    cambio: float


class StoreConfigUpdate(BaseModel):
    """Cambio de modo de negocio desde Ajustes (solo dueño)."""

    business_mode: Literal["retail", "food", "livestock", "hardware"]


class StoreSettingsUpdate(BaseModel):
    """Configuración regional de la tienda (dueño) y modo (solo Super Admin)."""

    business_mode: Optional[
        Literal["retail", "food", "livestock", "hardware"]
    ] = None
    country: Optional[CountryCode] = None
    language: Optional[Literal["es", "en", "ur"]] = None
    currency_code: Optional[
        Literal["MXN", "PKR", "USD", "GTQ", "HNL", "CRC", "PAB", "NIO"]
    ] = None
    currency_symbol: Optional[str] = Field(default=None, max_length=8)
    country_phone_code: Optional[str] = Field(default=None, max_length=6)
    timezone: Optional[str] = Field(default=None, max_length=60)
    default_price_multiplier: Optional[float] = Field(
        default=None, gt=0, le=100
    )
    round_sale_price: Optional[bool] = None

    @field_validator("country", mode="before")
    @classmethod
    def _pais_limpio(cls, value: Any) -> Any:
        if value is None:
            return None
        return _normalizar_pais(value)


# ---------------------------------------------------------------------------
# Escáner de notas / facturas de proveedor
# ---------------------------------------------------------------------------
class InvoiceParsedItemOut(BaseModel):
    name: str = ""
    quantity: float = 1
    unit_cost: float = 0
    suggested_price: Optional[float] = None
    sale_price: float = 0
    barcode: Optional[str] = None
    category: Optional[str] = None
    matched_product_id: Optional[str] = None
    matched_product_name: Optional[str] = None
    action: Literal["create", "update"] = "create"


class InvoiceParseOut(BaseModel):
    supplier: Optional[str] = None
    multiplier: float = 1.22
    round_sale_price: bool = False
    items: list[InvoiceParsedItemOut] = Field(default_factory=list)


class InvoiceApplyItem(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    name: str = Field(
        min_length=1,
        max_length=160,
        validation_alias=AliasChoices("name", "nombre"),
    )
    quantity: float = Field(
        default=1,
        ge=0,
        le=1_000_000,
        validation_alias=AliasChoices("quantity", "cantidad"),
    )
    unit_cost: float = Field(
        default=0,
        ge=0,
        le=100_000_000,
        validation_alias=AliasChoices("unit_cost", "precio_compra"),
    )
    sale_price: float = Field(
        default=0,
        ge=0,
        le=100_000_000,
        validation_alias=AliasChoices("sale_price", "precio_venta"),
    )
    barcode: Optional[str] = Field(
        default=None,
        max_length=80,
        validation_alias=AliasChoices("barcode", "codigo_barras"),
    )
    category: Optional[str] = Field(
        default=None,
        max_length=80,
        validation_alias=AliasChoices("category", "categoria"),
    )
    matched_product_id: Optional[str] = Field(default=None, max_length=60)


class InvoiceApplyRequest(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    supplier: Optional[str] = Field(
        default=None,
        max_length=120,
        validation_alias=AliasChoices("supplier", "proveedor"),
    )
    items: list[InvoiceApplyItem] = Field(min_length=1, max_length=100)


class InvoiceApplyOut(BaseModel):
    saved_count: int = 0
    created_count: int = 0
    updated_count: int = 0
    invoice_id: Optional[str] = None
    message: str = ""


class _VozBase(BaseModel):
    """Campos opcionales tolerantes que envían los distintos clientes.

    ``history`` y ``context`` pueden llegar ausentes, ``null`` o vacíos según
    la versión de la app; nunca deben provocar un 400/422 de validación.
    """

    history: list[Any] = Field(default_factory=list)
    context: dict[str, Any] = Field(default_factory=dict)

    @field_validator("history", mode="before")
    @classmethod
    def _history_seguro(cls, value: Any) -> list[Any]:
        if value is None:
            return []
        if isinstance(value, list):
            return value
        if isinstance(value, tuple):
            return list(value)
        return []

    @field_validator("context", mode="before")
    @classmethod
    def _context_seguro(cls, value: Any) -> dict[str, Any]:
        if value is None:
            return {}
        if isinstance(value, dict):
            return dict(value)
        return {}


class _VozTextoBase(_VozBase):
    """Texto dictado recortado y obligatorio (nunca espacios vacíos)."""

    text: str = Field(max_length=2000)

    @field_validator("text", mode="before")
    @classmethod
    def _limpiar_texto(cls, value: Any) -> str:
        if value is None:
            return ""
        return str(value).strip()

    @field_validator("text")
    @classmethod
    def _texto_obligatorio(cls, value: str) -> str:
        limpio = value.strip()
        if not limpio:
            raise ValueError("El texto dictado no puede estar vacío.")
        return limpio


class SupplierNoteVoiceRequest(_VozTextoBase):
    text: str = Field(max_length=8000)
    lang: str = "es"

    @field_validator("lang", mode="before")
    @classmethod
    def _lang_seguro(cls, value: Any) -> str:
        limpio = str(value or "").strip().lower()
        return limpio if limpio in ("es", "en", "ur") else "es"


class SupplierNoteItemOut(BaseModel):
    name: str = ""
    quantity: float = 1
    unit_cost: float = 0
    suggested_price: Optional[float] = None
    subtotal: float = 0


class SupplierNoteParseOut(BaseModel):
    supplier_name: Optional[str] = None
    items: list[SupplierNoteItemOut] = Field(default_factory=list)
    total: float = 0


# ---------------------------------------------------------------------------
# Turnos y corte por mesero (Modo Comida)
# ---------------------------------------------------------------------------
class TurnoAbrir(BaseModel):
    opening_cash: float = Field(default=0, ge=0, le=100_000_000)


class TurnoCerrar(BaseModel):
    actual_cash: float = Field(ge=0, le=100_000_000)


class TurnoOut(BaseModel):
    id: str
    opened_by: str = ""
    closed_by: Optional[str] = None
    opening_cash: float = 0
    expected_cash: float = 0
    actual_cash: Optional[float] = None
    difference: Optional[float] = None
    status: str = "open"
    ventas: float = 0
    cuentas: int = 0
    my_sales: float = 0
    my_orders: int = 0
    opened_at: Optional[datetime] = None
    closed_at: Optional[datetime] = None


class FoodEmployeeOut(BaseModel):
    name: str
    orders: int = 0
    total: float = 0


class FoodOrderTypeOut(BaseModel):
    table: float = 0
    takeout: float = 0
    delivery: float = 0


class FoodTopItemOut(BaseModel):
    name: str
    quantity: int = 0


class FoodSummaryOut(BaseModel):
    range: str = "day"
    desde: Optional[str] = None
    hasta: Optional[str] = None
    total_sales: float = 0
    orders_count: int = 0
    by_employee: list[FoodEmployeeOut] = Field(default_factory=list)
    by_order_type: FoodOrderTypeOut = Field(default_factory=FoodOrderTypeOut)
    top_items: list[FoodTopItemOut] = Field(default_factory=list)


class VoiceParseProduct(_VozTextoBase):
    """Transcripción a convertir en datos de producto."""

    categories: list[str] = Field(default_factory=list, max_length=100)

    @field_validator("categories", mode="before")
    @classmethod
    def _categorias_seguras(cls, value: Any) -> list[str]:
        if value is None:
            return []
        if isinstance(value, str):
            value = [value]
        if not isinstance(value, (list, tuple)):
            return []
        salida: list[str] = []
        for item in value:
            if item is None:
                continue
            limpio = str(item).strip()
            if limpio:
                salida.append(limpio)
            if len(salida) >= 100:
                break
        return salida


class VoiceParsedProduct(BaseModel):
    """Datos de producto extraídos del dictado."""

    name: str = ""
    category: str = ""
    price: float = 0
    quantity: int = 0
    specifications: str = ""


# ---------------------------------------------------------------------------
# Asistente de acciones (voz / texto)
# ---------------------------------------------------------------------------
class AssistantContext(BaseModel):
    """Contexto de la pantalla donde se pide la acción."""

    mode: str = "tienda"
    current_cart: list[dict] = Field(default_factory=list)

    @field_validator("mode", mode="before")
    @classmethod
    def _mode_seguro(cls, value: Any) -> str:
        limpio = str(value or "").strip()
        return limpio or "tienda"

    @field_validator("current_cart", mode="before")
    @classmethod
    def _carrito_seguro(cls, value: Any) -> list[dict]:
        if value is None:
            return []
        if not isinstance(value, (list, tuple)):
            return []
        return [dict(item) for item in value if isinstance(item, dict)]


class AssistantCommand(BaseModel):
    text: str = Field(max_length=1000)
    context: AssistantContext = Field(default_factory=AssistantContext)
    lang: str = "es"
    history: list[Any] = Field(default_factory=list)

    @field_validator("text", mode="before")
    @classmethod
    def _limpiar_texto(cls, value: Any) -> str:
        if value is None:
            return ""
        return str(value).strip()

    @field_validator("text")
    @classmethod
    def _texto_obligatorio(cls, value: str) -> str:
        limpio = value.strip()
        if not limpio:
            raise ValueError("El texto del comando no puede estar vacío.")
        return limpio

    @field_validator("context", mode="before")
    @classmethod
    def _contexto_seguro(cls, value: Any) -> Any:
        if value is None:
            return {}
        if isinstance(value, (AssistantContext, dict)):
            return value
        return {}

    @field_validator("history", mode="before")
    @classmethod
    def _history_seguro(cls, value: Any) -> list[Any]:
        if value is None:
            return []
        if isinstance(value, list):
            return value
        if isinstance(value, tuple):
            return list(value)
        return []

    @field_validator("lang", mode="before")
    @classmethod
    def _lang_seguro(cls, value: Any) -> str:
        limpio = str(value or "").strip().lower()
        return limpio if limpio in ("es", "en", "ur") else "es"


class AssistantAction(BaseModel):
    type: Literal[
        "add_to_cart",
        "remove_from_cart",
        "update_qty",
        "search_product",
        "clear_cart",
        "sort_cart",
        "update_price",
        "open_checkout",
        "create_category",
        "create_debtor",
        "create_product",
        "unknown",
    ] = "unknown"
    product_query: Optional[str] = None
    quantity: int = 1
    unit: Optional[str] = "pz"
    new_price: Optional[float] = None
    sort_by: Optional[str] = None
    category: Optional[str] = None
    notes: Optional[str] = None
    requires_confirmation: bool = False


class AssistantResponse(BaseModel):
    reply: str
    actions: list[AssistantAction] = Field(default_factory=list)


class VoiceAgentRequest(_VozTextoBase):
    """Mensaje conversacional del asistente (acepta ``message`` o ``text``).

    Los clientes nuevos envían ``message``; las versiones anteriores de la app
    mandaban ``text``. Ambos se aceptan y se recortan. ``history`` y
    ``context`` son opcionales y tolerantes a ``null``/basura para no romper el
    dictado con un 400 de validación.
    """

    lang: str = "es"
    message: Optional[str] = Field(default=None, max_length=2000)

    @model_validator(mode="before")
    @classmethod
    def _aceptar_message(cls, data: Any) -> Any:
        if isinstance(data, dict):
            datos = dict(data)
            mensaje = datos.get("message")
            if isinstance(mensaje, str) and mensaje.strip():
                datos["text"] = mensaje
            elif "text" not in datos and mensaje is not None:
                datos["text"] = mensaje
            return datos
        return data

    @field_validator("lang", mode="before")
    @classmethod
    def _lang_seguro(cls, value: Any) -> str:
        limpio = str(value or "").strip().lower()
        return limpio if limpio in ("es", "en", "ur") else "es"


class VoiceAgentAction(BaseModel):
    """Una acción propuesta por el asistente (registro, cálculo o consulta)."""

    type: str = "create_product"
    summary: str = ""
    expression: Optional[str] = None
    result: Any = None
    payload: dict[str, Any] = Field(default_factory=dict)
    missing_fields: list[str] = Field(default_factory=list, max_length=12)

    @field_validator("type", mode="before")
    @classmethod
    def _type_seguro(cls, value: Any) -> str:
        limpio = str(value or "").strip().lower()
        return limpio or "create_product"

    @field_validator("summary", mode="before")
    @classmethod
    def _summary_seguro(cls, value: Any) -> str:
        return " ".join(str(value or "").split())[:500]

    @field_validator("expression", mode="before")
    @classmethod
    def _expression_segura(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        limpio = str(value).strip()
        return limpio[:300] or None

    @field_validator("result", mode="before")
    @classmethod
    def _resultado_seguro(cls, value: Any) -> Any:
        if isinstance(value, (int, float, str, bool)) or value is None:
            return value
        if isinstance(value, dict):
            return {str(k): v for k, v in value.items()}
        if isinstance(value, (list, tuple)):
            return list(value)
        return str(value)

    @field_validator("payload", mode="before")
    @classmethod
    def _payload_seguro(cls, value: Any) -> dict[str, Any]:
        if value is None:
            return {}
        if isinstance(value, dict):
            return dict(value)
        return {}

    @field_validator("missing_fields", mode="before")
    @classmethod
    def _faltantes_seguros(cls, value: Any) -> list[str]:
        if value is None:
            return []
        if isinstance(value, str):
            value = [value]
        if not isinstance(value, (list, tuple)):
            return []
        salida: list[str] = []
        for item in value:
            if item is None:
                continue
            limpio = str(item).strip()
            if limpio and limpio not in salida:
                salida.append(limpio)
            if len(salida) >= 12:
                break
        return salida


class VoiceAgentResponse(BaseModel):
    reply: str = ""
    needs_clarification: bool = False
    actions: list[VoiceAgentAction] = Field(default_factory=list)


class VoiceAgentConfirmRequest(_VozBase):
    actions: list[VoiceAgentAction] = Field(min_length=1, max_length=50)

    @field_validator("actions", mode="before")
    @classmethod
    def _actions_seguras(cls, value: Any) -> list[Any]:
        if value is None:
            return []
        if isinstance(value, dict):
            return [value]
        if isinstance(value, tuple):
            return list(value)
        return value if isinstance(value, list) else []


class VoiceAgentConfirmOut(BaseModel):
    saved_count: int = 0
    message: str = ""
    results: list[dict[str, Any]] = Field(default_factory=list)


# ---------------------------------------------------------------------------
# Modo Ganado / Rancho
# ---------------------------------------------------------------------------
NextStepTipo = Literal[
    "Destete",
    "Vacunación",
    "Empadre",
    "Engorda",
    "Venta",
    "Otro",
]

_NEXT_STEP_ALIASES = {
    "destete": "Destete",
    "vacunacion": "Vacunación",
    "vacunación": "Vacunación",
    "empadre": "Empadre",
    "engorda": "Engorda",
    "venta": "Venta",
    "otro": "Otro",
}


def _limpiar_next_step(value: Any) -> Any:
    """Normaliza el tipo de siguiente movimiento (acepta sin acento)."""
    if value is None:
        return None
    if isinstance(value, str):
        limpio = " ".join(value.split())
        if not limpio:
            return None
        return _NEXT_STEP_ALIASES.get(limpio.lower(), limpio)
    return value


def _limpiar_next_step_note(value: Any) -> Any:
    if value is None:
        return None
    if isinstance(value, str):
        limpio = " ".join(value.split())
        return limpio or None
    return value


class AnimalCreate(BaseModel):
    tag_id: Optional[str] = Field(default=None, max_length=60)
    species: str = Field(default="Borrego", max_length=60)
    breed: str = Field(default="", max_length=80)
    weight_kg: float = Field(default=0, ge=0, le=100_000)
    birth_date: Optional[datetime] = None
    edad_anios: Optional[int] = Field(default=None, ge=0, le=60)
    edad_meses: Optional[int] = Field(default=None, ge=0, le=11)
    photo_base64: Optional[str] = None
    notes: Optional[str] = Field(default=None, max_length=1000)
    sex: Literal["female", "male", "unknown"] = "unknown"
    mother_id: Optional[str] = None
    father_id: Optional[str] = None
    next_step: Optional[NextStepTipo] = None
    next_step_note: Optional[str] = Field(default=None, max_length=240)
    next_step_date: Optional[datetime] = None

    @field_validator("next_step", mode="before")
    @classmethod
    def _validar_next_step(cls, value: Any) -> Any:
        return _limpiar_next_step(value)

    @field_validator("next_step_note", mode="before")
    @classmethod
    def _validar_next_step_note(cls, value: Any) -> Any:
        return _limpiar_next_step_note(value)


class AnimalUpdate(BaseModel):
    tag_id: Optional[str] = Field(default=None, max_length=60)
    species: Optional[str] = Field(default=None, max_length=60)
    breed: Optional[str] = Field(default=None, max_length=80)
    weight_kg: Optional[float] = Field(default=None, ge=0, le=100_000)
    birth_date: Optional[datetime] = None
    photo_base64: Optional[str] = None
    notes: Optional[str] = Field(default=None, max_length=1000)
    sex: Optional[Literal["female", "male", "unknown"]] = None
    mother_id: Optional[str] = None
    father_id: Optional[str] = None
    next_step: Optional[NextStepTipo] = None
    next_step_note: Optional[str] = Field(default=None, max_length=240)
    next_step_date: Optional[datetime] = None

    @field_validator("next_step", mode="before")
    @classmethod
    def _validar_next_step(cls, value: Any) -> Any:
        return _limpiar_next_step(value)

    @field_validator("next_step_note", mode="before")
    @classmethod
    def _validar_next_step_note(cls, value: Any) -> Any:
        return _limpiar_next_step_note(value)


class AnimalSell(BaseModel):
    sale_price: Optional[float] = Field(default=None, ge=0, le=100_000_000)
    buyer_name: Optional[str] = Field(default=None, max_length=120)
    sale_notes: Optional[str] = Field(default=None, max_length=500)
    sold_at: Optional[datetime] = None


class AnimalOut(BaseModel):
    id: str
    tag_id: Optional[str] = None
    species: str = "Borrego"
    breed: str = ""
    weight_kg: float = 0
    birth_date: Optional[datetime] = None
    photo_base64: Optional[str] = None
    notes: Optional[str] = None
    status: str = "active"
    sale_price: Optional[float] = None
    sold_at: Optional[datetime] = None
    buyer_name: Optional[str] = None
    sale_notes: Optional[str] = None
    sex: str = "unknown"
    mother_id: Optional[str] = None
    father_id: Optional[str] = None
    next_step: Optional[str] = None
    next_step_note: Optional[str] = None
    next_step_date: Optional[datetime] = None
    offspring_count: int = 0
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


class CriaOut(BaseModel):
    id: str
    tag_id: Optional[str] = None
    species: str = ""
    breed: str = ""
    sex: str = "unknown"
    birth_date: Optional[datetime] = None
    weight_kg: float = 0
    photo_base64: Optional[str] = None
    status: str = "active"
    sale_price: Optional[float] = None
    next_step: Optional[str] = None
    next_step_note: Optional[str] = None
    next_step_date: Optional[datetime] = None


class LineageParentOut(BaseModel):
    id: str
    tag_id: Optional[str] = None
    species: str = ""
    breed: str = ""
    sex: str = "unknown"
    birth_date: Optional[datetime] = None
    photo_base64: Optional[str] = None
    status: str = "active"
    next_step: Optional[str] = None
    next_step_note: Optional[str] = None
    next_step_date: Optional[datetime] = None


class LineageOut(BaseModel):
    animal: AnimalOut
    mother: Optional[LineageParentOut] = None
    father: Optional[LineageParentOut] = None
    offspring: list[CriaOut] = Field(default_factory=list)


class CriasOut(BaseModel):
    total: int = 0
    crias: list[CriaOut] = Field(default_factory=list)


class AnimalTreeNodeOut(BaseModel):
    """Nodo del árbol de descendencia (raíz → crías → nietos)."""

    id: str
    tag_id: Optional[str] = None
    species: str = "Borrego"
    breed: str = ""
    weight_kg: float = 0
    birth_date: Optional[datetime] = None
    photo_base64: Optional[str] = None
    status: str = "active"
    sex: str = "unknown"
    next_step: Optional[str] = None
    next_step_note: Optional[str] = None
    next_step_date: Optional[datetime] = None
    offspring_count: int = 0
    children: list["AnimalTreeNodeOut"] = Field(default_factory=list)


class AnimalTreeOut(BaseModel):
    root: AnimalTreeNodeOut


AnimalTreeNodeOut.model_rebuild()
AnimalTreeOut.model_rebuild()


class InsumoCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    category: Literal["Pastura", "Alimento", "Medicamento", "Herramienta"] = (
        "Pastura"
    )
    quantity: float = Field(default=0, ge=0, le=10_000_000)
    unit: Literal["paca", "bulto", "kg", "l", "pza"] = "paca"
    min_stock: float = Field(default=0, ge=0, le=10_000_000)


class InsumoUpdate(BaseModel):
    name: Optional[str] = Field(default=None, max_length=120)
    category: Optional[
        Literal["Pastura", "Alimento", "Medicamento", "Herramienta"]
    ] = None
    quantity: Optional[float] = Field(default=None, ge=0, le=10_000_000)
    unit: Optional[Literal["paca", "bulto", "kg", "l", "pza"]] = None
    min_stock: Optional[float] = Field(default=None, ge=0, le=10_000_000)
    # Ajuste rápido atómico (+ surtir / - usar).
    delta: Optional[float] = Field(default=None, ge=-10_000_000, le=10_000_000)


class InsumoOut(BaseModel):
    id: str
    name: str
    category: str = "Pastura"
    quantity: float = 0
    unit: str = "paca"
    min_stock: float = 0
    updated_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Asistente de Comida (voz / texto libre)
# ---------------------------------------------------------------------------
class VoiceParseFood(_VozTextoBase):
    """Frase libre para el asistente de comida."""


class FoodOrderItemAI(BaseModel):
    name: str = ""
    quantity: int = Field(default=1, ge=1, le=100_000)
    modifiers: list[str] = Field(default_factory=list)
    notes: str = ""


class FoodOrderAI(BaseModel):
    order_type: Optional[Literal["table", "takeout", "delivery"]] = None
    label: Optional[str] = None
    customer_name: Optional[str] = None
    customer_phone: Optional[str] = None
    items: list[FoodOrderItemAI] = Field(default_factory=list)


class FoodMenuItemAI(BaseModel):
    name: Optional[str] = None
    category: Optional[str] = None
    price: Optional[float] = None
    cost: Optional[float] = None


class FoodIngredientAI(BaseModel):
    name: Optional[str] = None
    unit: Optional[str] = None
    delta: Optional[float] = None


class FoodAssistantOut(BaseModel):
    action: Literal[
        "create_order",
        "add_to_order",
        "create_menu_item",
        "update_ingredient",
    ] = "create_order"
    order: Optional[FoodOrderAI] = None
    menu_item: Optional[FoodMenuItemAI] = None
    ingredient: Optional[FoodIngredientAI] = None


# ---------------------------------------------------------------------------
# Asistente de Ganado (voz / texto libre)
# ---------------------------------------------------------------------------
class VoiceParseLivestock(_VozTextoBase):
    """Frase libre para el asistente de ganado."""


class LivestockAnimalAI(BaseModel):
    tag_id: Optional[str] = None
    mother_name_or_tag: Optional[str] = None
    father_name_or_tag: Optional[str] = None
    mother_id: Optional[str] = None
    father_id: Optional[str] = None
    species: Optional[str] = None
    breed: Optional[str] = None
    weight_kg: Optional[float] = None
    sex: Optional[Literal["female", "male", "unknown"]] = None
    notes: Optional[str] = None
    sale_price: Optional[float] = None
    birth_date: Optional[str] = None
    edad_anios: Optional[int] = None
    edad_meses: Optional[int] = None


class LivestockSupplyAI(BaseModel):
    name: Optional[str] = None
    unit: Optional[str] = None
    delta: Optional[float] = None


class LivestockAssistantOut(BaseModel):
    action: Literal[
        "create_animal",
        "update_animal",
        "sell_animal",
        "update_supply",
        "unknown",
    ] = "unknown"
    animal: Optional[LivestockAnimalAI] = None
    supply: Optional[LivestockSupplyAI] = None


# ---------------------------------------------------------------------------
# Proveedores y agenda de llegadas
# ---------------------------------------------------------------------------
class SupplierCreate(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    name: str = Field(
        min_length=1,
        max_length=120,
        validation_alias=AliasChoices("name", "nombre"),
    )
    phone: Optional[str] = Field(
        default=None,
        max_length=40,
        validation_alias=AliasChoices("phone", "telefono"),
    )
    products_note: Optional[str] = Field(
        default=None,
        max_length=240,
        validation_alias=AliasChoices("products_note", "nota_productos"),
    )
    next_visit_date: datetime = Field(
        validation_alias=AliasChoices("next_visit_date", "proxima_visita")
    )
    recurrence: Literal["once", "weekly", "biweekly", "monthly"] = "once"
    last_visit_note: Optional[str] = Field(default=None, max_length=240)
    # Monto pendiente (cuentas por pagar) y datos de la deuda.
    monto_por_pagar: float = Field(default=0.0)
    fecha_proximo_pago: Optional[datetime] = Field(default=None)
    nota_deuda: Optional[str] = Field(default=None, max_length=240)

    @field_validator("name")
    @classmethod
    def _nombre_limpio(cls, value: str) -> str:
        limpio = " ".join(str(value).split())
        if not limpio:
            raise ValueError("El nombre del proveedor no puede estar vacío")
        return limpio

    @field_validator("phone", "products_note", "last_visit_note", "nota_deuda")
    @classmethod
    def _texto_limpio(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        return " ".join(str(value).split()) or None


class SupplierUpdate(BaseModel):
    """Actualización parcial de un proveedor (saldo, fecha y nota de deuda)."""

    model_config = ConfigDict(populate_by_name=True)
    monto_por_pagar: Optional[float] = None
    fecha_proximo_pago: Optional[datetime] = None
    nota_deuda: Optional[str] = Field(default=None, max_length=240)


class SupplierStatusUpdate(BaseModel):
    status: Literal["arrived", "missed"]
    next_visit_date: Optional[datetime] = None
    note: Optional[str] = Field(default=None, max_length=240)


class SupplierOut(BaseModel):
    id: str
    name: str
    phone: Optional[str] = None
    products_note: Optional[str] = None
    next_visit_date: datetime
    recurrence: str = "once"
    last_status: str = "pending"
    missed_count: int = 0
    last_visit_note: Optional[str] = None
    last_visit_at: Optional[datetime] = None
    # Cuentas por pagar (monto pendiente, fecha de pago y nota de la deuda).
    monto_por_pagar: float = 0.0
    fecha_proximo_pago: Optional[datetime] = None
    nota_deuda: Optional[str] = None
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Modo Ferretería: cotizaciones y asistente
# ---------------------------------------------------------------------------
class ShelfCreate(BaseModel):
    """Anaquel / sección personalizada de ferretería."""

    model_config = ConfigDict(populate_by_name=True)

    nombre: str = Field(
        min_length=1,
        max_length=80,
        validation_alias=AliasChoices("nombre", "name"),
    )
    codigo: Optional[str] = Field(
        default=None,
        max_length=40,
        validation_alias=AliasChoices("codigo", "code", "etiqueta"),
    )
    descripcion: Optional[str] = Field(
        default=None,
        max_length=240,
        validation_alias=AliasChoices("descripcion", "description"),
    )
    orden: Optional[int] = Field(
        default=None,
        ge=0,
        le=100_000,
        validation_alias=AliasChoices("orden", "sort_order"),
    )

    @field_validator("nombre", mode="before")
    @classmethod
    def _nombre_limpio(cls, value: Any) -> str:
        limpio = " ".join(str(value or "").split())
        if not limpio:
            raise ValueError("El nombre del anaquel no puede estar vacío")
        return limpio

    @field_validator("codigo", "descripcion", mode="before")
    @classmethod
    def _texto_limpio(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        return " ".join(str(value).split()) or None

    @field_validator("orden", mode="before")
    @classmethod
    def _orden_limpio(cls, value: Any) -> Optional[int]:
        if value is None or (isinstance(value, str) and not value.strip()):
            return None
        return value


class ShelfUpdate(BaseModel):
    """Edita nombre, código, descripción u orden de un anaquel."""

    model_config = ConfigDict(populate_by_name=True)

    nombre: Optional[str] = Field(
        default=None,
        min_length=1,
        max_length=80,
        validation_alias=AliasChoices("nombre", "name"),
    )
    codigo: Optional[str] = Field(
        default=None,
        max_length=40,
        validation_alias=AliasChoices("codigo", "code", "etiqueta"),
    )
    descripcion: Optional[str] = Field(
        default=None,
        max_length=240,
        validation_alias=AliasChoices("descripcion", "description"),
    )
    orden: Optional[int] = Field(
        default=None,
        ge=0,
        le=100_000,
        validation_alias=AliasChoices("orden", "sort_order"),
    )

    @field_validator("nombre", mode="before")
    @classmethod
    def _nombre_limpio(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        limpio = " ".join(str(value).split())
        if not limpio:
            raise ValueError("El nombre del anaquel no puede estar vacío")
        return limpio

    @field_validator("codigo", "descripcion", mode="before")
    @classmethod
    def _texto_limpio(cls, value: Any) -> Optional[str]:
        if value is None:
            return None
        return " ".join(str(value).split()) or None

    @field_validator("orden", mode="before")
    @classmethod
    def _orden_limpio(cls, value: Any) -> Optional[int]:
        if value is None or (isinstance(value, str) and not value.strip()):
            return None
        return value


class ShelfOut(BaseModel):
    id: str
    name: str
    # Alias heredado para clientes anteriores.
    nombre: str = ""
    code: Optional[str] = None
    description: Optional[str] = None
    sort_order: int = 0
    product_count: int = 0
    created_at: Optional[datetime] = None
    updated_at: Optional[datetime] = None


class CotizacionItem(BaseModel):
    item_id: Optional[str] = Field(default=None, max_length=60)
    name: str = Field(min_length=1, max_length=160)
    size_spec: Optional[str] = Field(default=None, max_length=80)
    qty: float = Field(default=1, ge=0.001, le=1_000_000)
    unit_type: Literal["pza", "metro", "kg", "litro", "caja", "bulto"] = "pza"
    unit_price: float = Field(default=0, ge=0, le=100_000_000)
    subtotal: Optional[float] = Field(default=None, ge=0, le=100_000_000)


class CotizacionCreate(BaseModel):
    customer_name: Optional[str] = Field(default=None, max_length=120)
    customer_phone: Optional[str] = Field(default=None, max_length=40)
    project_name: Optional[str] = Field(default=None, max_length=160)
    items: list[CotizacionItem] = Field(min_length=1, max_length=200)
    expires_at: Optional[datetime] = None


class CotizacionUpdate(BaseModel):
    customer_name: Optional[str] = Field(default=None, max_length=120)
    customer_phone: Optional[str] = Field(default=None, max_length=40)
    project_name: Optional[str] = Field(default=None, max_length=160)
    items: Optional[list[CotizacionItem]] = None
    status: Optional[Literal["pending", "approved", "cancelled"]] = None
    expires_at: Optional[datetime] = None


class CotizacionOut(BaseModel):
    id: str
    customer_name: Optional[str] = None
    customer_phone: Optional[str] = None
    project_name: Optional[str] = None
    items: list[CotizacionItem] = Field(default_factory=list)
    total: float = 0
    status: str = "pending"
    created_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None


class VoiceParseHardware(_VozTextoBase):
    """Frase libre para el asistente de ferretería."""


class HardwareItemAI(BaseModel):
    name: str = ""
    size_spec: Optional[str] = None
    quantity: float = 1
    unit_type: Optional[str] = None
    unit_price: Optional[float] = None


class HardwareNewProductAI(BaseModel):
    name: Optional[str] = None
    brand: Optional[str] = None
    size_spec: Optional[str] = None
    location: Optional[str] = None
    shelf: Optional[str] = None
    shelf_id: Optional[str] = None
    unit_type: Optional[str] = None
    price: Optional[float] = None
    quantity: Optional[float] = None
    supplier: Optional[str] = None


class HardwareAssistantOut(BaseModel):
    action: Literal[
        "add_to_sale", "create_quote", "create_product", "restock_product"
    ] = "add_to_sale"
    customer_name: Optional[str] = None
    project_name: Optional[str] = None
    items: list[HardwareItemAI] = Field(default_factory=list)
    new_product: Optional[HardwareNewProductAI] = None

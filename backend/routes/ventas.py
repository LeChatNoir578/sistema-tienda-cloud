"""Rutas de cobro: crea la cuenta, descuenta stock y la guarda en el corte."""

from __future__ import annotations

from fastapi import APIRouter, Depends, status

from ..dependencies import get_current_tienda, get_current_user
from ..models import VentaCobroRequest, VentaOut
from ..serializers import doc_to_api
from ..ventas_service import registrar_cobro

router = APIRouter(prefix="/ventas", tags=["Ventas"])


@router.post("/cobrar", response_model=VentaOut, status_code=status.HTTP_201_CREATED)
async def cobrar_venta(
    payload: VentaCobroRequest,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> VentaOut:
    """Cobra una cuenta: valida efectivo, descuenta inventario y registra el corte."""
    documento = await registrar_cobro(
        payload.items,
        usuario_id=str(usuario["_id"]),
        tienda_id=tienda_id,
        monto_recibido=payload.monto_recibido,
        deductions=payload.deductions,
        entry_method=payload.entry_method,
    )
    return VentaOut(**doc_to_api(documento))

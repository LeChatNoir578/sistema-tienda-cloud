"""Rutas de cobro: crea la cuenta, descuenta stock y la guarda en el corte."""

from __future__ import annotations

from fastapi import APIRouter, Depends, status

from ..database import get_db
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    identidad_usuario,
)
from ..idempotencia import duplicado, recordar, respuesta_previa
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
    previa = await respuesta_previa(tienda_id, payload.client_tx_id)
    if previa and previa.get("doc_id"):
        doc = await get_db().ventas_cuentas.find_one(
            {"_id": previa["doc_id"], "tienda_id": tienda_id}
        )
        if doc is not None:
            return duplicado(VentaOut(**doc_to_api(doc), duplicate=True))

    creado_por, rol = identidad_usuario(usuario)
    documento = await registrar_cobro(
        payload.items,
        usuario_id=str(usuario["_id"]),
        tienda_id=tienda_id,
        monto_recibido=payload.monto_recibido,
        deductions=payload.deductions,
        entry_method=payload.entry_method,
        created_by=creado_por,
        created_by_role=rol,
        client_tx_id=payload.client_tx_id,
    )
    await recordar(
        tienda_id,
        payload.client_tx_id,
        "create_invoice",
        coleccion="ventas_cuentas",
        doc_id=documento["_id"],
    )
    return VentaOut(**doc_to_api(documento))

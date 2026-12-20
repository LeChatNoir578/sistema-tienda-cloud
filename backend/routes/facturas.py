"""Rutas base de facturación (fase 2) listas para conectar desde el frontend."""

from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException, Query, status

from ..database import get_db
from ..dependencies import (
    get_current_tienda,
    get_current_user,
    identidad_usuario,
    object_id_or_400,
)
from ..models import FacturaCreate, FacturaOut
from ..serializers import doc_to_api
from ..ventas_service import registrar_cobro

logger = logging.getLogger("sistema_tienda.facturas")

router = APIRouter(prefix="/facturas", tags=["Facturas"])


@router.get("", response_model=list[FacturaOut])
async def listar_facturas(
    limite: int = Query(default=100, ge=1, le=500),
    tienda_id: str = Depends(get_current_tienda),
) -> list[FacturaOut]:
    """Lista las facturas más recientes del negocio (máximo 500)."""
    documentos = (
        await get_db()
        .facturas.find({"tienda_id": tienda_id})
        .sort("fecha", -1)
        .limit(limite)
        .to_list(None)
    )
    return [FacturaOut(**doc_to_api(documento)) for documento in documentos]


@router.get("/{factura_id}", response_model=FacturaOut)
async def obtener_factura(
    factura_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> FacturaOut:
    """Obtiene una factura por ID."""
    oid = object_id_or_400(factura_id)
    documento = await get_db().facturas.find_one(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Factura no encontrada",
        )
    return FacturaOut(**doc_to_api(documento))


@router.post("", response_model=FacturaOut, status_code=status.HTTP_201_CREATED)
async def crear_factura(
    payload: FacturaCreate,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> FacturaOut:
    """Compatibilidad: cobra con la misma lógica de ventas y cortes.

    La ruta oficial para el Dashboard es ``POST /ventas/cobrar``; esta se
    conserva para clientes anteriores y también deja el registro en
    ``ventas_cuentas``.
    """
    creado_por, rol = identidad_usuario(usuario)
    documento = await registrar_cobro(
        payload.items,
        usuario_id=str(usuario["_id"]),
        tienda_id=tienda_id,
        deductions=payload.deductions,
        entry_method="scanner",
        created_by=creado_por,
        created_by_role=rol,
    )
    return FacturaOut(**doc_to_api(documento))

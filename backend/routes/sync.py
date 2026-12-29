"""Sincronización en lote de operaciones capturadas sin conexión."""

from __future__ import annotations

import logging
from typing import Any

import json

from datetime import datetime, timezone

from bson import ObjectId

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.responses import Response

from ..database import get_db
from ..dependencies import get_current_modo, get_current_tienda, get_current_user
from ..models import (
    DeudorCargo,
    DeudorCreate,
    DeudorPago,
    DepositoCreate,
    EncargoCreate,
    ProductoCreate,
    ProductoExpressRequest,
    SyncBatchOut,
    SyncBatchRequest,
    SyncOperation,
    SyncOperationResult,
    VentaCobroRequest,
)
from . import deudores, extras, productos, ventas
from .proveedores import _supplier_out

logger = logging.getLogger("sistema_tienda.sync")

router = APIRouter(
    prefix="/sync",
    tags=["Sincronización offline"],
    dependencies=[Depends(get_current_user)],
)


def _payload(op: SyncOperation) -> dict[str, Any]:
    """Payload del teléfono + el client_tx_id de la operación."""
    return {**op.payload, "client_tx_id": op.client_tx_id}


async def _ejecutar(
    op: SyncOperation, usuario: dict, tienda_id: str, modo: str
) -> Any:
    """Reutiliza la misma lógica de las rutas normales."""
    payload = _payload(op)
    tipo = op.type

    if tipo == "create_invoice":
        return await ventas.cobrar_venta(
            VentaCobroRequest(**payload),
            usuario=usuario,
            tienda_id=tienda_id,
        )
    if tipo == "create_product":
        return await productos.crear_producto(
            ProductoCreate(**payload), tienda_id=tienda_id
        )
    if tipo == "create_product_express":
        return await productos.alta_express(
            ProductoExpressRequest(**payload), tienda_id=tienda_id
        )
    if tipo == "create_debtor":
        return await deudores.crear_deudor(
            DeudorCreate(**payload),
            tienda_id=tienda_id,
            usuario=usuario,
        )
    if tipo == "charge_debtor":
        debtor_id = str(payload.pop("debtor_id", ""))
        if not debtor_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Falta debtor_id",
            )
        return await deudores.cargar_deuda(
            debtor_id, DeudorCargo(**payload), tienda_id=tienda_id
        )
    if tipo == "pay_debtor":
        debtor_id = str(payload.pop("debtor_id", ""))
        if not debtor_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Falta debtor_id",
            )
        return await deudores.pagar_deuda(
            debtor_id,
            DeudorPago(**payload),
            usuario=usuario,
            tienda_id=tienda_id,
        )
    if tipo == "create_deposit":
        return await extras.crear_importe(
            DepositoCreate(**payload),
            tienda_id=tienda_id,
            usuario=usuario,
        )
    if tipo == "create_order":
        return await extras.crear_encargo(
            EncargoCreate(**payload),
            tienda_id=tienda_id,
            usuario=usuario,
        )
    if tipo == "abono":
        # Marca como pagado: el saldo pendiente del proveedor pasa a cero.
        supplier_id = str(payload.pop("id", ""))
        if not supplier_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Falta id del proveedor",
            )
        db = get_db()
        try:
            oid = ObjectId(supplier_id)
        except Exception:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Proveedor inválido",
            )
        actual = await db.suppliers.find_one(
            {"_id": oid, "store_id": tienda_id}
        )
        if actual is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Proveedor no encontrado",
            )
        await db.suppliers.update_one(
            {"_id": actual["_id"]},
            {
                "$set": {
                    "monto_por_pagar": 0.0,
                    "updated_at": datetime.now(timezone.utc),
                }
            },
        )
        actual["monto_por_pagar"] = 0.0
        return _supplier_out(actual)
    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail=f"Tipo de operación no soportado: {tipo}",
    )


@router.post("/batch", response_model=SyncBatchOut)
async def sincronizar_lote(
    payload: SyncBatchRequest,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
    modo: str = Depends(get_current_modo),
) -> SyncBatchOut:
    """Aplica las operaciones pendientes del teléfono sin duplicarlas."""
    resultados: list[SyncOperationResult] = []
    ok = duplicados = errores = 0

    for op in payload.operations:
        try:
            resultado = await _ejecutar(op, usuario, tienda_id, modo)

            # Las respuestas duplicadas (200 OK) vienen como Response: se
            # interpretan aquí para reportarlas como "duplicate".
            if isinstance(resultado, Response):
                cuerpo = resultado.body
                texto = cuerpo.decode() if isinstance(cuerpo, bytes) else str(cuerpo)
                contenido = json.loads(texto) if texto else {}
                es_duplicado = bool(contenido.get("duplicate", False))
                data = contenido if isinstance(contenido, dict) else None
            else:
                es_duplicado = bool(getattr(resultado, "duplicate", False))
                data = (
                    resultado.model_dump(mode="json")
                    if hasattr(resultado, "model_dump")
                    else resultado
                )

            if es_duplicado:
                duplicados += 1
            else:
                ok += 1
            resultados.append(
                SyncOperationResult(
                    client_tx_id=op.client_tx_id,
                    type=op.type,
                    status="duplicate" if es_duplicado else "ok",
                    data=data if isinstance(data, dict) else None,
                )
            )
        except HTTPException as exc:
            errores += 1
            resultados.append(
                SyncOperationResult(
                    client_tx_id=op.client_tx_id,
                    type=op.type,
                    status="error",
                    detail=str(exc.detail),
                )
            )
        except Exception:  # noqa: BLE001 - una operación no tumba el lote
            logger.exception("Error sincronizando %s", op.client_tx_id)
            errores += 1
            resultados.append(
                SyncOperationResult(
                    client_tx_id=op.client_tx_id,
                    type=op.type,
                    status="error",
                    detail="No se pudo aplicar la operación.",
                )
            )

    # Marca de sincronización de la tienda (panel de administración).
    if ObjectId.is_valid(tienda_id):
        try:
            await get_db().negocios.update_one(
                {"_id": ObjectId(tienda_id)},
                {"$set": {"last_sync_at": datetime.now(timezone.utc)}},
            )
        except Exception:  # noqa: BLE001
            logger.exception("No se pudo actualizar last_sync_at")

    return SyncBatchOut(
        results=resultados,
        ok=ok,
        duplicates=duplicados,
        errors=errores,
    )

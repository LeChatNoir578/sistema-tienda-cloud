"""Panel de Super Administrador: tiendas, planes, accesos, auditoría y errores."""

from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument

from ..auditoria import registrar_auditoria
from ..countries import defaults_country, normalizar_country
from ..database import get_db
from ..dependencies import object_id_or_400, require_superadmin
from ..models import (
    AdminAuditoriaOut,
    AdminCountryUpdate,
    AdminModoUpdate,
    AdminDetalleTiendaOut,
    AdminErrorOut,
    AdminEstadoUpdate,
    AdminPlanAccion,
    AdminPlanUpdate,
    AdminResetAccess,
    AdminSuscripcionOut,
    AdminTiendaOut,
    MensajeOut,
)
from ..security import hash_password
from ..serializers import doc_to_api
from ..suscripciones import (
    contar_registros,
    dias_restantes,
    estado_efectivo,
    fecha_utc,
    limite_prueba,
    modo_tienda,
)

logger = logging.getLogger("sistema_tienda.admin")

router = APIRouter(
    prefix="/admin",
    tags=["Super Administrador"],
    dependencies=[Depends(require_superadmin)],
)

ACCIONES_ESTADO = {
    "active": "store_reactivated",
    "suspended": "store_suspended",
    "read_only": "store_read_only",
}


async def _tienda_out(
    doc: dict[str, Any], *, detalle: bool = False
) -> AdminTiendaOut:
    db = get_db()
    store_id = str(doc["_id"])
    campos = {
        "id": store_id,
        "nombre": doc.get("nombre", "Tienda"),
        "status": doc.get("status", "active"),
        "plan": doc.get("plan", "pilot"),
        "payment_status": doc.get("payment_status", "pending"),
        "paid_until": doc.get("paid_until"),
        "last_sale_at": doc.get("last_sale_at"),
        "last_sync_at": doc.get("last_sync_at"),
        "productos": await db.productos.count_documents({"tienda_id": store_id}),
        "ventas": await db.ventas_cuentas.count_documents(
            {"tienda_id": store_id}
        ),
        "usuarios": await db.usuarios.count_documents({"tienda_id": store_id}),
        "business_mode": doc.get("business_mode", "retail"),
        "country": normalizar_country(doc.get("country")),
        "creado_en": doc.get("creado_en"),
    }
    if not detalle:
        return AdminTiendaOut(**campos)

    owner = await _owner_de_tienda(store_id)
    return AdminDetalleTiendaOut(
        **campos,
        owner_username=(owner or {}).get("username"),
        owner_name=(owner or {}).get("display_name"),
    )


async def _owner_de_tienda(store_id: str) -> Optional[dict[str, Any]]:
    db = get_db()
    owner = await db.usuarios.find_one({"tienda_id": store_id, "role": "owner"})
    if owner is None:
        owner = await db.usuarios.find_one(
            {
                "tienda_id": store_id,
                "rol": {"$in": ["admin", "owner"]},
            }
        )
    if owner is None:
        owner = await db.usuarios.find_one({"tienda_id": store_id})
    return owner


@router.get("/stores", response_model=list[AdminTiendaOut])
async def listar_tiendas() -> list[AdminTiendaOut]:
    """Todas las tiendas con estado, plan, pago, fechas y conteos."""
    documentos = await (
        get_db().negocios.find({}).sort("creado_en", -1).to_list(None)
    )
    return [await _tienda_out(doc) for doc in documentos]


async def _suscripcion_out(doc: dict[str, Any]) -> AdminSuscripcionOut:
    tienda_id = str(doc["_id"])
    modo = modo_tienda(doc)
    nombre = str(doc.get("nombre") or "Tienda")
    estado = estado_efectivo(doc)
    vitalicio = estado == "lifetime"
    return AdminSuscripcionOut(
        id=tienda_id,
        store_id=tienda_id,
        name=nombre,
        nombre=nombre,
        business_mode=modo,
        subscription_status=estado,
        subscription_expires_at=(
            None
            if vitalicio
            else fecha_utc(doc.get("subscription_expires_at"))
        ),
        days_remaining=(
            None
            if vitalicio
            else dias_restantes(doc.get("subscription_expires_at"))
        ),
        free_item_limit=limite_prueba(doc),
        record_count=await contar_registros(tienda_id, modo),
        last_payment_at=fecha_utc(doc.get("last_payment_at")),
        last_payment_notes=doc.get("last_payment_notes"),
    )


# Debe ir antes de /stores/{store_id} para que "subscriptions" no se
# interprete como un id de tienda.
@router.get(
    "/stores/subscriptions", response_model=list[AdminSuscripcionOut]
)
async def listar_suscripciones() -> list[AdminSuscripcionOut]:
    """Estado de suscripción y conteo de registros por tienda."""
    documentos = await (
        get_db().negocios.find({}).sort("creado_en", -1).to_list(None)
    )
    return [await _suscripcion_out(doc) for doc in documentos]


@router.post(
    "/stores/{store_id}/activate-plan",
    response_model=AdminSuscripcionOut,
)
async def activar_plan(
    store_id: str,
    payload: AdminPlanAccion,
    admin: dict = Depends(require_superadmin),
) -> AdminSuscripcionOut:
    """Activa, renueva o vuelve vitalicia una suscripción."""
    oid: ObjectId = object_id_or_400(store_id)
    db = get_db()
    tienda = await db.negocios.find_one({"_id": oid})
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )

    momento = datetime.now(timezone.utc)
    cambios: dict[str, Any] = {
        "last_payment_at": momento,
        "last_payment_notes": payload.notes,
    }
    estado_tienda = str(tienda.get("status") or "").strip().lower()
    if estado_tienda != "suspended":
        # Un pago/activación quita el bloqueo manual de solo lectura.
        cambios["status"] = "active"
    if payload.days == "lifetime" or estado_efectivo(tienda) == "lifetime":
        # Una tienda vitalicia nunca se degrada a un plan con vencimiento.
        cambios.update(
            {"subscription_status": "lifetime", "subscription_expires_at": None}
        )
        detalle = "lifetime"
    else:
        expira = fecha_utc(tienda.get("subscription_expires_at"))
        base = expira if expira and expira > momento else momento
        dias = int(payload.days)
        cambios.update(
            {
                "subscription_status": "active",
                "subscription_expires_at": base + timedelta(days=dias),
            }
        )
        detalle = f"{dias} días"

    actualizada = await db.negocios.find_one_and_update(
        {"_id": oid}, {"$set": cambios}, return_document=ReturnDocument.AFTER
    )
    await registrar_auditoria(
        "subscription_activated",
        actor=admin,
        store_id=store_id,
        store_name=(actualizada or tienda).get("nombre"),
        details={"plan": detalle, "notes": payload.notes},
    )
    return await _suscripcion_out(actualizada or tienda)


@router.post(
    "/stores/{store_id}/expire-plan",
    response_model=AdminSuscripcionOut,
)
async def expirar_plan(
    store_id: str,
    admin: dict = Depends(require_superadmin),
) -> AdminSuscripcionOut:
    """Suspende la suscripción manualmente (pruebas o falta de pago).

    El estado ``lifetime`` es irreversible: nunca se expira ni se escribe
    una fecha de vencimiento sobre él.
    """
    oid: ObjectId = object_id_or_400(store_id)
    db = get_db()
    tienda = await db.negocios.find_one({"_id": oid})
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    if estado_efectivo(tienda) == "lifetime":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Una suscripción vitalicia no puede expirarse.",
        )
    actualizada = await db.negocios.find_one_and_update(
        {
            "_id": oid,
            "subscription_status": {"$in": ["preview", "active", "expired"]},
        },
        {
            "$set": {
                "subscription_status": "expired",
                "subscription_expires_at": datetime.now(timezone.utc),
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if actualizada is None:
        actual = await db.negocios.find_one(
            {"_id": oid}, {"subscription_status": 1}
        )
        if actual is not None and estado_efectivo(actual) == "lifetime":
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Una suscripción vitalicia no puede expirarse.",
            )
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    await registrar_auditoria(
        "subscription_expired",
        actor=admin,
        store_id=store_id,
        store_name=actualizada.get("nombre"),
        details={"manual": True},
    )
    return await _suscripcion_out(actualizada)


@router.get("/stores/{store_id}", response_model=AdminDetalleTiendaOut)
async def detalle_tienda(
    store_id: str,
    admin: dict = Depends(require_superadmin),
) -> AdminDetalleTiendaOut:
    """Detalle de una tienda. Queda auditado como acceso de soporte."""
    oid: ObjectId = object_id_or_400(store_id)
    tienda = await get_db().negocios.find_one({"_id": oid})
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    salida = await _tienda_out(tienda, detalle=True)
    await registrar_auditoria(
        "support_access",
        actor=admin,
        store_id=store_id,
        store_name=tienda.get("nombre"),
        details={"owner_username": salida.owner_username},
    )
    return salida


@router.patch("/stores/{store_id}/status", response_model=AdminTiendaOut)
async def cambiar_estado(
    store_id: str,
    payload: AdminEstadoUpdate,
    admin: dict = Depends(require_superadmin),
) -> AdminTiendaOut:
    """Activa, suspende o deja en solo lectura sin borrar datos."""
    oid: ObjectId = object_id_or_400(store_id)
    tienda = await get_db().negocios.find_one_and_update(
        {"_id": oid},
        {
            "$set": {
                "status": payload.status,
                "actualizado_en": datetime.now(timezone.utc),
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    await registrar_auditoria(
        ACCIONES_ESTADO[payload.status],
        actor=admin,
        store_id=store_id,
        store_name=tienda.get("nombre"),
        details={"status": payload.status},
    )
    return await _tienda_out(tienda)


@router.patch("/stores/{store_id}/country", response_model=AdminTiendaOut)
async def cambiar_pais(
    store_id: str,
    payload: AdminCountryUpdate,
    admin: dict = Depends(require_superadmin),
) -> AdminTiendaOut:
    """Cambia el país de la tienda y sincroniza sus valores regionales."""
    oid: ObjectId = object_id_or_400(store_id)
    regionales = defaults_country(payload.country)
    tienda = await get_db().negocios.find_one_and_update(
        {"_id": oid},
        {
            "$set": {
                "country": payload.country,
                **regionales,
                "actualizado_en": datetime.now(timezone.utc),
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    await registrar_auditoria(
        "country_changed",
        actor=admin,
        store_id=store_id,
        store_name=tienda.get("nombre"),
        details={"country": payload.country},
    )
    return await _tienda_out(tienda)


@router.patch("/stores/{store_id}/plan", response_model=AdminTiendaOut)
async def cambiar_plan(
    store_id: str,
    payload: AdminPlanUpdate,
    admin: dict = Depends(require_superadmin),
) -> AdminTiendaOut:
    """Actualiza plan, estado de pago y fecha de vigencia.

    Si el pago queda como ``paid`` con vigencia futura, la tienda deja de
    estar en solo lectura/modo exploración: se reactiva ``status`` y, salvo
    que sea vitalicia, la suscripción pasa a ``active`` con esa vigencia.
    """
    oid: ObjectId = object_id_or_400(store_id)
    db = get_db()
    tienda_actual = await db.negocios.find_one({"_id": oid})
    if tienda_actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )

    momento = datetime.now(timezone.utc)
    pago = (
        payload.payment_status
        if payload.payment_status is not None
        else str(tienda_actual.get("payment_status") or "").strip().lower()
    )
    if pago == "pagado":
        pago = "paid"
    vigencia = (
        fecha_utc(payload.paid_until)
        if payload.paid_until is not None
        else fecha_utc(tienda_actual.get("paid_until"))
    )
    cambios: dict[str, Any] = {
        "plan": payload.plan,
        "actualizado_en": momento,
    }
    if payload.payment_status is not None:
        cambios["payment_status"] = payload.payment_status
    if vigencia is not None:
        cambios["paid_until"] = vigencia

    pagado_vigente = (
        pago == "paid" and vigencia is not None and vigencia > momento
    )
    if pagado_vigente:
        if str(tienda_actual.get("status") or "").strip().lower() != "suspended":
            cambios["status"] = "active"
        if estado_efectivo(tienda_actual) != "lifetime":
            cambios["subscription_status"] = "active"
            cambios["subscription_expires_at"] = vigencia

    tienda = await db.negocios.find_one_and_update(
        {"_id": oid}, {"$set": cambios}, return_document=ReturnDocument.AFTER
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    await registrar_auditoria(
        "plan_changed",
        actor=admin,
        store_id=store_id,
        store_name=tienda.get("nombre"),
        details={
            "plan": payload.plan,
            "payment_status": payload.payment_status,
            "paid_until": vigencia.isoformat() if vigencia else None,
            "reactivated": pagado_vigente,
            "status": tienda.get("status"),
            "subscription_status": tienda.get("subscription_status"),
        },
    )
    return await _tienda_out(tienda)


@router.post("/stores/{store_id}/reset-access", response_model=MensajeOut)
async def restablecer_acceso(
    store_id: str,
    payload: AdminResetAccess,
    admin: dict = Depends(require_superadmin),
) -> MensajeOut:
    """Restablece la contraseña del dueño o desactiva a un empleado."""
    oid: ObjectId = object_id_or_400(store_id)
    db = get_db()
    tienda = await db.negocios.find_one({"_id": oid}, {"nombre": 1})
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    if payload.new_password is None and payload.employee_id is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Indica new_password o employee_id.",
        )

    mensajes: list[str] = []

    if payload.new_password is not None:
        owner = await _owner_de_tienda(store_id)
        if owner is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="La tienda no tiene cuenta de dueño.",
            )
        await db.usuarios.update_one(
            {"_id": owner["_id"]},
            {
                "$set": {
                    "password_hash": hash_password(payload.new_password),
                    "actualizado_en": datetime.now(timezone.utc),
                }
            },
        )
        mensajes.append(f"Contraseña de {owner.get('username')} restablecida")
        await registrar_auditoria(
            "reset_access",
            actor=admin,
            store_id=store_id,
            store_name=tienda.get("nombre"),
            details={"owner_username": owner.get("username")},
        )

    if payload.employee_id is not None:
        empleado_oid: ObjectId = object_id_or_400(payload.employee_id)
        activo = payload.active if payload.active is not None else False
        empleado = await db.usuarios.find_one_and_update(
            {"_id": empleado_oid, "tienda_id": store_id},
            {"$set": {"active": activo}},
            return_document=ReturnDocument.AFTER,
        )
        if empleado is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Empleado no encontrado en la tienda.",
            )
        mensajes.append(
            f"Empleado {empleado.get('username')} "
            f"{'activado' if activo else 'desactivado'}"
        )
        await registrar_auditoria(
            "employee_activated" if activo else "employee_deactivated",
            actor=admin,
            store_id=store_id,
            store_name=tienda.get("nombre"),
            details={"employee_username": empleado.get("username")},
        )

    return MensajeOut(ok=True, mensaje=" · ".join(mensajes))


@router.get("/audit-logs", response_model=list[AdminAuditoriaOut])
async def listar_auditoria(
    store_id: Optional[str] = Query(default=None, max_length=40),
    action: Optional[str] = Query(default=None, max_length=60),
    limite: int = Query(default=100, ge=1, le=500),
) -> list[AdminAuditoriaOut]:
    """Registro de actividad filtrable por tienda y acción."""
    filtro: dict[str, Any] = {}
    if store_id:
        filtro["store_id"] = store_id
    if action:
        filtro["action"] = action
    documentos = (
        await get_db()
        .audit_logs.find(filtro)
        .sort("created_at", -1)
        .limit(limite)
        .to_list(None)
    )
    return [AdminAuditoriaOut(**doc_to_api(doc)) for doc in documentos]


@router.get("/errors", response_model=list[AdminErrorOut])
async def listar_errores(
    limite: int = Query(default=50, ge=1, le=200),
) -> list[AdminErrorOut]:
    """Fallas recientes de la API (las últimas 200 se conservan)."""
    documentos = (
        await get_db()
        .error_logs.find({})
        .sort("created_at", -1)
        .limit(limite)
        .to_list(None)
    )
    return [AdminErrorOut(**doc_to_api(doc)) for doc in documentos]


@router.patch("/stores/{store_id}/mode", response_model=AdminTiendaOut)
async def cambiar_modo_admin(
    store_id: str,
    payload: AdminModoUpdate,
    admin: dict = Depends(require_superadmin),
) -> AdminTiendaOut:
    """Cambia el giro de una tienda (solo Super Admin, con auditoría)."""
    oid: ObjectId = object_id_or_400(store_id)
    tienda = await get_db().negocios.find_one_and_update(
        {"_id": oid},
        {
            "$set": {
                "business_mode": payload.business_mode,
                "actualizado_en": datetime.now(timezone.utc),
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if tienda is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Tienda no encontrada"
        )
    await registrar_auditoria(
        "mode_changed",
        actor=admin,
        store_id=store_id,
        store_name=tienda.get("nombre"),
        details={"business_mode": payload.business_mode},
    )
    return await _tienda_out(tienda)

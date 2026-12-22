"""Analítica de ventas: resumen de hoy, semana, mes e histórico."""

from __future__ import annotations

import asyncio
import logging
from bson import ObjectId
from datetime import date, datetime, timedelta
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query

from ..database import get_db
from ..dependencies import (
    filtro_modo,
    get_current_tienda,
    get_current_user,
    object_id_or_400,
    require_modo,
    require_owner,
)
from ..models import (
    CuentaRecienteOut,
    FoodEmployeeOut,
    FoodOrderTypeOut,
    FoodSummaryOut,
    FoodTopItemOut,
    DesgloseDiaOut,
    HistoricoItemOut,
    HistoricoOut,
    ResumenPeriodoOut,
    ResumenReportesOut,
    SemanaResumenOut,
    VentaItemOut,
)
from ..tz import ahora_local, localizar

logger = logging.getLogger("sistema_tienda.reportes")

router = APIRouter(
    prefix="/reportes",
    tags=["Reportes"],
    dependencies=[Depends(get_current_user), Depends(require_owner)],
)

DIAS_SEMANA = (
    "Lunes",
    "Martes",
    "Miércoles",
    "Jueves",
    "Viernes",
    "Sábado",
    "Domingo",
)

MESES = (
    "enero",
    "febrero",
    "marzo",
    "abril",
    "mayo",
    "junio",
    "julio",
    "agosto",
    "septiembre",
    "octubre",
    "noviembre",
    "diciembre",
)


async def _ajustes_tienda(tienda_id: str) -> tuple[Optional[str], str]:
    """Zona horaria y modo activo de la tienda."""
    if not ObjectId.is_valid(tienda_id):
        return None, "retail"
    tienda = await get_db().negocios.find_one(
        {"_id": ObjectId(tienda_id)}, {"timezone": 1, "business_mode": 1}
    )
    tienda = tienda or {}
    return tienda.get("timezone"), (tienda.get("business_mode") or "retail")


def _redondear(valor: Any) -> float:
    return round(float(valor or 0), 2)


async def _resumen_periodo(filtro: dict[str, Any]) -> ResumenPeriodoOut:
    """Agrupa una colección de ventas y devuelve sus totales."""
    pipeline = [
        {"$match": filtro},
        {
            "$project": {
                "total": 1,
                "unidades": {"$sum": "$items.cantidad"},
            }
        },
        {
            "$group": {
                "_id": None,
                "total_dinero": {"$sum": "$total"},
                "numero_ventas": {"$sum": 1},
                "productos_vendidos": {"$sum": "$unidades"},
            }
        },
    ]
    documentos = await get_db().ventas_cuentas.aggregate(pipeline).to_list(1)
    if not documentos:
        return ResumenPeriodoOut()
    documento = documentos[0]
    return ResumenPeriodoOut(
        total_dinero=_redondear(documento.get("total_dinero", 0)),
        numero_ventas=int(documento.get("numero_ventas", 0)),
        productos_vendidos=int(documento.get("productos_vendidos", 0)),
    )


async def _desglose_semana(
    inicio: date, fin: date, base: dict[str, Any]
) -> list[DesgloseDiaOut]:
    """Totales por día de lunes a domingo, incluyendo días sin ventas."""
    pipeline = [
        {
            "$match": {
                **base,
                "dia_str": {
                    "$gte": inicio.isoformat(),
                    "$lte": fin.isoformat(),
                },
            }
        },
        {"$project": {"dia_str": 1, "total": 1}},
        {"$group": {"_id": "$dia_str", "total": {"$sum": "$total"}}},
    ]
    documentos = (
        await get_db().ventas_cuentas.aggregate(pipeline).to_list(None)
    )
    totales = {
        str(documento.get("_id")): _redondear(documento.get("total", 0))
        for documento in documentos
    }

    desglose: list[DesgloseDiaOut] = []
    for indice in range(7):
        dia = inicio + timedelta(days=indice)
        clave = dia.isoformat()
        desglose.append(
            DesgloseDiaOut(
                fecha=clave,
                dia_nombre=DIAS_SEMANA[indice],
                total=totales.get(clave, 0.0),
            )
        )
    return desglose


def _cuenta_reciente(
    documento: dict[str, Any], tz_nombre: Optional[str] = None
) -> CuentaRecienteOut:
    """Convierte un documento de venta en el ticket legible de la lista."""
    fecha = documento.get("fecha")
    local = (
        localizar(fecha, tz_nombre)
        if isinstance(fecha, datetime)
        else ahora_local(tz_nombre)
    )

    items: list[VentaItemOut] = []
    for item in documento.get("items", []):
        cantidad = int(item.get("cantidad", 0))
        precio = _redondear(item.get("precio_unitario", 0))
        items.append(
            VentaItemOut(
                producto_id=item.get("producto_id"),
                nombre=str(item.get("nombre", "")),
                cantidad=cantidad,
                precio_unitario=precio,
                subtotal=_redondear(
                    item.get("subtotal", cantidad * precio)
                ),
                is_free_item=bool(item.get("is_free_item", False)),
                peso_kg=item.get("peso_kg"),
            )
        )

    return CuentaRecienteOut(
        id=str(documento.get("_id", "")),
        folio=str(documento.get("folio", "")),
        fecha=fecha if isinstance(fecha, datetime) else None,
        hora=local.strftime("%H:%M"),
        dia_str=str(
            documento.get("dia_str", local.strftime("%Y-%m-%d"))
        ),
        unidades=int(
            documento.get(
                "unidades",
                sum(item.cantidad for item in items),
            )
        ),
        subtotal=_redondear(
            documento.get(
                "subtotal",
                sum(item.subtotal for item in items),
            )
        ),
        deductions=[
            {
                "motivo": str(deduccion.get("motivo", "Descuento")),
                "monto": _redondear(deduccion.get("monto", 0)),
            }
            for deduccion in documento.get("deductions", []) or []
        ],
        total=_redondear(documento.get("total", 0)),
        monto_recibido=_redondear(
            documento.get("monto_recibido", documento.get("total", 0))
        ),
        cambio=_redondear(documento.get("cambio", 0)),
        created_by=documento.get("created_by"),
        created_by_role=documento.get("created_by_role"),
        items=items,
    )


def _etiqueta_semana(periodo: str) -> str:
    """Convierte ``2026-W48`` en una etiqueta legible en español."""
    try:
        anio_texto, semana_texto = periodo.split("-W")
        anio = int(anio_texto)
        semana = int(semana_texto)
        lunes = date.fromisocalendar(anio, semana, 1)
        domingo = lunes + timedelta(days=6)
        if lunes.month == domingo.month:
            rango = f"{lunes.day}–{domingo.day} {MESES[lunes.month - 1]}"
        else:
            rango = (
                f"{lunes.day} {MESES[lunes.month - 1]}–"
                f"{domingo.day} {MESES[domingo.month - 1]}"
            )
        return f"Semana {semana} · {rango} {anio}"
    except (TypeError, ValueError):
        return periodo


def _etiqueta_mes(periodo: str) -> str:
    """Convierte ``2026-11`` en ``Noviembre 2026``."""
    try:
        anio_texto, mes_texto = periodo.split("-")
        mes = int(mes_texto)
        return f"{MESES[mes - 1].capitalize()} {int(anio_texto)}"
    except (TypeError, ValueError, IndexError):
        return periodo


@router.get("/resumen", response_model=ResumenReportesOut)
async def resumen_reportes(
    tienda_id: str = Depends(get_current_tienda),
) -> ResumenReportesOut:
    """Totales de hoy, semana y mes, más las últimas 20 cuentas del negocio."""
    tz_nombre, modo = await _ajustes_tienda(tienda_id)
    base = filtro_modo(tienda_id, modo)
    local = ahora_local(tz_nombre)
    hoy_str = local.strftime("%Y-%m-%d")
    inicio_semana = local.date() - timedelta(days=local.weekday())
    fin_semana = inicio_semana + timedelta(days=6)
    mes_str = local.strftime("%Y-%m")

    hoy, semana, desglose, mes, documentos = await asyncio.gather(
        _resumen_periodo({**base, "dia_str": hoy_str}),
        _resumen_periodo(
            {
                **base,
                "dia_str": {
                    "$gte": inicio_semana.isoformat(),
                    "$lte": fin_semana.isoformat(),
                },
            }
        ),
        _desglose_semana(inicio_semana, fin_semana, base),
        _resumen_periodo({**base, "mes_str": mes_str}),
        get_db()
        .ventas_cuentas.find(base)
        .sort("fecha", -1)
        .limit(20)
        .to_list(None),
    )

    return ResumenReportesOut(
        hoy=hoy,
        semana_actual=SemanaResumenOut(
            total_dinero=semana.total_dinero,
            numero_ventas=semana.numero_ventas,
            productos_vendidos=semana.productos_vendidos,
            desglose_por_dia=desglose,
        ),
        mes_actual=mes,
        ultimas_cuentas=[
            _cuenta_reciente(documento, tz_nombre) for documento in documentos
        ],
    )


@router.get("/historico", response_model=HistoricoOut)
async def historico_ventas(
    periodo: Literal["semanal", "mensual"] = Query(
        default="semanal",
        description="Agrupa semanas ISO o meses anteriores al actual",
    ),
    tienda_id: str = Depends(get_current_tienda),
) -> HistoricoOut:
    """Historial de semanas o meses anteriores para comparar el negocio."""
    tz_nombre, modo = await _ajustes_tienda(tienda_id)
    base = filtro_modo(tienda_id, modo)
    local = ahora_local(tz_nombre)

    if periodo == "semanal":
        anio, semana, _ = local.isocalendar()
        actual = f"{anio}-W{semana:02d}"
        campo = "$semana_iso"
        filtro = {**base, "semana_iso": {"$lt": actual}}
        etiqueta = _etiqueta_semana
    else:
        actual = local.strftime("%Y-%m")
        campo = "$mes_str"
        filtro = {**base, "mes_str": {"$lt": actual}}
        etiqueta = _etiqueta_mes

    pipeline = [
        {"$match": filtro},
        {
            "$project": {
                "periodo": campo,
                "total": 1,
                "unidades": {"$sum": "$items.cantidad"},
            }
        },
        {
            "$group": {
                "_id": "$periodo",
                "total_dinero": {"$sum": "$total"},
                "numero_ventas": {"$sum": 1},
                "productos_vendidos": {"$sum": "$unidades"},
            }
        },
        {"$sort": {"_id": -1}},
        {"$limit": 12},
    ]
    documentos = (
        await get_db().ventas_cuentas.aggregate(pipeline).to_list(None)
    )

    elementos = [
        HistoricoItemOut(
            periodo=str(documento["_id"]),
            etiqueta=etiqueta(str(documento["_id"])),
            total_dinero=_redondear(documento.get("total_dinero", 0)),
            numero_ventas=int(documento.get("numero_ventas", 0)),
            productos_vendidos=int(documento.get("productos_vendidos", 0)),
        )
        for documento in documentos
        if documento.get("_id")
    ]
    return HistoricoOut(periodo=periodo, elementos=elementos)


@router.get("/food-summary", response_model=FoodSummaryOut)
async def resumen_comida(
    fecha: Optional[str] = Query(default=None, description="AAAA-MM-DD"),
    range: Literal["day", "week", "month"] = Query(default="day"),
    shift_id: Optional[str] = Query(default=None),
    tienda_id: str = Depends(get_current_tienda),
    _modo: dict = Depends(require_modo("food")),
) -> FoodSummaryOut:
    """Corte del Modo Comida: por empleado, tipo de servicio y top 5."""
    tz_nombre, modo = await _ajustes_tienda(tienda_id)
    filtro_base = filtro_modo(tienda_id, modo)
    local = ahora_local(tz_nombre)
    if fecha:
        try:
            dia = date.fromisoformat(fecha)
        except ValueError as exc:
            raise HTTPException(
                status_code=400, detail="La fecha debe ser AAAA-MM-DD"
            ) from exc
    else:
        dia = local.date()

    desde_str = hasta_str = None
    if shift_id:
        oid = object_id_or_400(shift_id)
        turno = await get_db().shifts.find_one(
            {"_id": oid, "tienda_id": tienda_id}
        )
        if turno is None:
            raise HTTPException(status_code=404, detail="Turno no encontrado")
        desde = turno.get("opened_at")
        hasta = turno.get("closed_at") or datetime.now(timezone.utc)
        filtro: dict[str, Any] = {
            "tienda_id": tienda_id,
            "fecha": {"$gte": desde, "$lte": hasta},
        }
        etiqueta = "shift"
        desde_str = localizar(desde).isoformat()
        hasta_str = localizar(hasta).isoformat()
    else:
        etiqueta = range
        if range == "day":
            filtro = {**filtro_base, "dia_str": dia.isoformat()}
        elif range == "week":
            anio, semana, _ = dia.isocalendar()
            filtro = {
                **filtro_base,
                "semana_iso": f"{anio}-W{semana:02d}",
            }
        else:
            filtro = {
                **filtro_base,
                "mes_str": dia.strftime("%Y-%m"),
            }

    documentos = await (
        get_db()
        .ventas_cuentas.find(
            filtro, {"total": 1, "items": 1, "created_by": 1, "order_type": 1}
        )
        .to_list(None)
    )

    total_ventas = 0.0
    empleados: dict[str, dict[str, Any]] = {}
    tipos = {"table": 0.0, "takeout": 0.0, "delivery": 0.0}
    articulos: dict[str, int] = {}

    for documento in documentos:
        total = _redondear(documento.get("total", 0))
        total_ventas += total
        nombre = str(documento.get("created_by") or "Sin nombre")
        fila = empleados.setdefault(nombre, {"nombre": nombre, "cuentas": 0, "total": 0.0})
        fila["cuentas"] += 1
        fila["total"] = _redondear(fila["total"] + total)

        tipo = str(documento.get("order_type") or "table")
        if tipo not in tipos:
            tipo = "table"
        tipos[tipo] = _redondear(tipos[tipo] + total)

        for item in documento.get("items", []) or []:
            nombre_item = str(item.get("nombre") or "").strip()
            if not nombre_item:
                continue
            articulos[nombre_item] = articulos.get(nombre_item, 0) + int(
                item.get("cantidad", 1) or 1
            )

    top = sorted(
        articulos.items(), key=lambda par: par[1], reverse=True
    )[:5]

    return FoodSummaryOut(
        range=etiqueta,
        desde=desde_str,
        hasta=hasta_str,
        total_sales=_redondear(total_ventas),
        orders_count=len(documentos),
        by_employee=[
            FoodEmployeeOut(
                name=fila["nombre"],
                orders=fila["cuentas"],
                total=fila["total"],
            )
            for fila in sorted(
                empleados.values(), key=lambda f: f["total"], reverse=True
            )
        ],
        by_order_type=FoodOrderTypeOut(**tipos),
        top_items=[
            FoodTopItemOut(name=nombre, quantity=cantidad)
            for nombre, cantidad in top
        ],
    )

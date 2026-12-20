"""Analítica de ventas: resumen de hoy, semana, mes e histórico."""

from __future__ import annotations

import asyncio
import logging
from datetime import date, datetime, timedelta
from typing import Any, Literal

from fastapi import APIRouter, Depends, Query

from ..database import get_db
from ..dependencies import get_current_tienda, get_current_user, require_owner
from ..models import (
    CuentaRecienteOut,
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
    inicio: date, fin: date, tienda_id: str
) -> list[DesgloseDiaOut]:
    """Totales por día de lunes a domingo, incluyendo días sin ventas."""
    pipeline = [
        {
            "$match": {
                "tienda_id": tienda_id,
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


def _cuenta_reciente(documento: dict[str, Any]) -> CuentaRecienteOut:
    """Convierte un documento de venta en el ticket legible de la lista."""
    fecha = documento.get("fecha")
    local = (
        localizar(fecha)
        if isinstance(fecha, datetime)
        else ahora_local()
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
    local = ahora_local()
    hoy_str = local.strftime("%Y-%m-%d")
    inicio_semana = local.date() - timedelta(days=local.weekday())
    fin_semana = inicio_semana + timedelta(days=6)
    mes_str = local.strftime("%Y-%m")

    hoy, semana, desglose, mes, documentos = await asyncio.gather(
        _resumen_periodo({"tienda_id": tienda_id, "dia_str": hoy_str}),
        _resumen_periodo(
            {
                "tienda_id": tienda_id,
                "dia_str": {
                    "$gte": inicio_semana.isoformat(),
                    "$lte": fin_semana.isoformat(),
                },
            }
        ),
        _desglose_semana(inicio_semana, fin_semana, tienda_id),
        _resumen_periodo({"tienda_id": tienda_id, "mes_str": mes_str}),
        get_db()
        .ventas_cuentas.find({"tienda_id": tienda_id})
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
            _cuenta_reciente(documento) for documento in documentos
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
    local = ahora_local()

    if periodo == "semanal":
        anio, semana, _ = local.isocalendar()
        actual = f"{anio}-W{semana:02d}"
        campo = "$semana_iso"
        filtro = {"tienda_id": tienda_id, "semana_iso": {"$lt": actual}}
        etiqueta = _etiqueta_semana
    else:
        actual = local.strftime("%Y-%m")
        campo = "$mes_str"
        filtro = {"tienda_id": tienda_id, "mes_str": {"$lt": actual}}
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

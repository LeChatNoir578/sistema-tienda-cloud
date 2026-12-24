"""Respaldo y exportación de datos de la tienda (JSON, CSV y snapshots)."""

from __future__ import annotations

import csv
import io
import json
import logging
from datetime import datetime, timezone
from typing import Any, Callable

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Response, status

from ..database import get_db
from ..dependencies import get_current_tienda, get_current_user, require_owner
from ..models import MensajeOut
from ..tz import ahora_local, localizar

logger = logging.getLogger("sistema_tienda.backup")

router = APIRouter(
    prefix="/backup",
    tags=["Respaldo de Datos"],
    dependencies=[Depends(get_current_user), Depends(require_owner)],
)

# Clave pública -> colección de MongoDB.
COLECCIONES: dict[str, str] = {
    "products": "productos",
    "categories": "categories",
    "invoices": "ventas_cuentas",
    "debtors": "debtors",
    "deposits": "deposits",
    "orders": "orders",
}

# Las demás colecciones son por tienda; las categorías base son globales
# y las personalizadas se filtran por la tienda autenticada.
POR_TIENDA = {"products", "invoices", "debtors", "deposits", "orders"}

MAX_SNAPSHOTS = 7


def _filtro(clave: str, tienda_id: str) -> dict[str, Any]:
    if clave == "categories":
        return {
            "$or": [
                {"base": True},
                {"tienda_id": tienda_id},
            ]
        }
    return {"tienda_id": tienda_id} if clave in POR_TIENDA else {}


def _jsonable(valor: Any) -> Any:
    """Convierte ObjectId/datetime en tipos serializables para JSON/CSV."""
    if isinstance(valor, ObjectId):
        return str(valor)
    if isinstance(valor, datetime):
        return localizar(valor).isoformat()
    if isinstance(valor, dict):
        return {str(k): _jsonable(v) for k, v in valor.items()}
    if isinstance(valor, (list, tuple)):
        return [_jsonable(v) for v in valor]
    return valor


def _documento(doc: dict[str, Any]) -> dict[str, Any]:
    data = dict(doc)
    oid = data.pop("_id", None)
    if oid is not None:
        data["id"] = str(oid)
    return _jsonable(data)


async def _recolectar(tienda_id: str) -> dict[str, list[dict[str, Any]]]:
    db = get_db()
    salida: dict[str, list[dict[str, Any]]] = {}
    for clave, coleccion in COLECCIONES.items():
        docs = await db[coleccion].find(_filtro(clave, tienda_id)).to_list(None)
        salida[clave] = [_documento(doc) for doc in docs]
    return salida


async def _tz(tienda_id: str) -> Optional[str]:
    if not ObjectId.is_valid(tienda_id):
        return None
    tienda = await get_db().negocios.find_one(
        {"_id": ObjectId(tienda_id)}, {"timezone": 1}
    )
    return (tienda or {}).get("timezone")


def _nombre_archivo(
    prefijo: str, extension: str, tz_nombre: Optional[str] = None
) -> str:
    return (
        f"{prefijo}_{ahora_local(tz_nombre).strftime('%Y-%m-%d')}"
        f".{extension}"
    )


# ---------------------------------------------------------------------------
# JSON completo
# ---------------------------------------------------------------------------
@router.get("/export-json")
async def exportar_json(
    tienda_id: str = Depends(get_current_tienda),
) -> Response:
    """Respaldo completo de la tienda en un .json descargable."""
    datos = await _recolectar(tienda_id)
    tz_nombre = await _tz(tienda_id)
    payload = {
        "tienda_id": tienda_id,
        # Zona horaria configurada de la tienda.
        "exported_at": localizar(
            datetime.now(timezone.utc), tz_nombre
        ).isoformat(),
        **datos,
    }
    contenido = json.dumps(payload, ensure_ascii=False, indent=2)
    nombre = _nombre_archivo("respaldo_tienda", "json", tz_nombre)
    return Response(
        content=contenido,
        media_type="application/json",
        headers={
            "Content-Disposition": f'attachment; filename="{nombre}"'
        },
    )


# ---------------------------------------------------------------------------
# CSV por colección (Excel, utf-8-sig)
# ---------------------------------------------------------------------------
def _texto_restas(doc: dict[str, Any]) -> str:
    partes = [
        f"{d.get('motivo') or d.get('reason', '')}: "
        f"{float(d.get('monto') or d.get('amount', 0)):.2f}"
        for d in doc.get("deductions", []) or []
    ]
    return " | ".join(partes)


def _texto_items(doc: dict[str, Any]) -> str:
    return "; ".join(
        f"{int(item.get('quantity', item.get('cantidad', 1)))}x "
        f"{item.get('name') or item.get('nombre', '')}"
        for item in doc.get("items", []) or []
    )


def _especificaciones(doc: dict[str, Any]) -> str:
    value = doc.get("especificaciones")
    if value is None:
        return ""
    if isinstance(value, dict):
        return " · ".join(f"{k}: {v}" for k, v in value.items())
    return str(value)


def _fecha_corta(valor: Any) -> str:
    if isinstance(valor, datetime):
        return localizar(valor).strftime("%Y-%m-%d %H:%M")
    return str(valor or "")


COLUMNAS_CSV: dict[
    str, tuple[list[str], Callable[[dict[str, Any]], list[Any]]]
] = {
    "products": (
        ["nombre", "codigo", "categoria", "especificaciones", "precio"],
        lambda d: [
            d.get("nombre", ""),
            d.get("codigo_barras") or "",
            d.get("categoria", ""),
            _especificaciones(d),
            d.get("precio_venta", 0),
        ],
    ),
    "invoices": (
        ["fecha", "metodo", "subtotal", "restas", "total"],
        lambda d: [
            _fecha_corta(d.get("fecha")),
            d.get("entry_method", "scanner"),
            d.get("subtotal", d.get("total", 0)),
            _texto_restas(d),
            d.get("total", 0),
        ],
    ),
    "debtors": (
        ["nombre", "motivo", "cosas_que_pidio", "deuda_actual"],
        lambda d: [
            d.get("name", ""),
            d.get("reason") or "",
            _texto_items(d),
            d.get("total_debt", 0),
        ],
    ),
    "deposits": (
        ["nombre", "envases", "prestado", "dinero_a_regresar"],
        lambda d: [
            d.get("name", ""),
            d.get("bottles_count", 0),
            "Sí" if d.get("is_borrowed") else "No",
            d.get("refund_amount", 0),
        ],
    ),
    "orders": (
        ["nombre", "descripcion"],
        lambda d: [d.get("name", ""), d.get("description", "")],
    ),
}

PREFIJOS_CSV = {
    "products": "inventario",
    "invoices": "ventas",
    "debtors": "fiado_deudores",
    "deposits": "importes_envases",
    "orders": "encargos",
}


@router.get("/export-csv/{collection}")
async def exportar_csv(
    collection: str,
    tienda_id: str = Depends(get_current_tienda),
) -> Response:
    """Exporta una colección en CSV compatible con Excel (utf-8-sig)."""
    if collection not in COLUMNAS_CSV:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=(
                f"Colección '{collection}' no exportable. "
                f"Opciones: {', '.join(COLUMNAS_CSV)}"
            ),
        )

    cabeceras, fila = COLUMNAS_CSV[collection]
    db = get_db()
    documentos = await (
        db[COLECCIONES[collection]]
        .find(_filtro(collection, tienda_id))
        .to_list(None)
    )

    buffer = io.StringIO()
    writer = csv.writer(buffer, lineterminator="\r\n")
    writer.writerow(cabeceras)
    for documento in documentos:
        writer.writerow([_jsonable(v) for v in fila(documento)])

    # BOM para que Excel reconozca acentos (utf-8-sig).
    contenido = "\ufeff" + buffer.getvalue()
    nombre = _nombre_archivo(
        PREFIJOS_CSV.get(collection, collection),
        "csv",
        await _tz(tienda_id),
    )
    return Response(
        content=contenido.encode("utf-8"),
        media_type="text/csv; charset=utf-8",
        headers={
            "Content-Disposition": f'attachment; filename="{nombre}"'
        },
    )


# ---------------------------------------------------------------------------
# Snapshots en la nube (máximo 7 por tienda)
# ---------------------------------------------------------------------------
def _meta_snapshot(doc: dict) -> dict:
    return {
        "id": str(doc.get("_id", "")),
        "fecha": _jsonable(doc.get("creado_en")),
        "exported_at": doc.get("exported_at", ""),
        "resumen": doc.get("resumen", {}),
    }


@router.post("/snapshot")
async def crear_snapshot(
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> dict:
    """Guarda una copia en `backups` y conserva sólo las últimas 7."""
    db = get_db()
    ahora = datetime.now(timezone.utc)
    datos = await _recolectar(tienda_id)
    resumen = {clave: len(lista) for clave, lista in datos.items()}

    documento = {
        "tienda_id": tienda_id,
        "creado_en": ahora,
        "exported_at": localizar(
            ahora,
            await _tz(tienda_id),
        ).isoformat(),
        "resumen": resumen,
        "data": datos,
        "usuario_id": str(usuario["_id"]),
    }
    resultado = await db.backups.insert_one(documento)
    documento["_id"] = resultado.inserted_id

    # Conservar sólo los últimos 7 respaldos de esta tienda.
    antiguos = await (
        db.backups.find({"tienda_id": tienda_id})
        .sort("creado_en", -1)
        .skip(MAX_SNAPSHOTS)
        .to_list(None)
    )
    if antiguos:
        await db.backups.delete_many(
            {"_id": {"$in": [doc["_id"] for doc in antiguos]}}
        )

    return _meta_snapshot(documento)


@router.get("/snapshots")
async def listar_snapshots(
    tienda_id: str = Depends(get_current_tienda),
) -> list[dict]:
    """Metadatos de los respaldos guardados (sin los datos pesados)."""
    documentos = await (
        get_db()
        .backups.find({"tienda_id": tienda_id}, {"data": 0})
        .sort("creado_en", -1)
        .to_list(MAX_SNAPSHOTS)
    )
    return [_meta_snapshot(doc) for doc in documentos]


@router.delete("/snapshot/{snapshot_id}", response_model=MensajeOut)
async def eliminar_snapshot(
    snapshot_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    """Elimina un respaldo guardado de esta tienda."""
    from ..dependencies import object_id_or_400

    oid: ObjectId = object_id_or_400(snapshot_id)
    eliminado = await get_db().backups.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Respaldo no encontrado",
        )
    return MensajeOut(
        ok=True, mensaje="Respaldo eliminado", id=str(oid)
    )

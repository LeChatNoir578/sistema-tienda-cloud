"""Modo Ganado / Rancho: animales, genealogía e insumos."""

from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from bson import ObjectId
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pymongo import ReturnDocument

from ..auditoria import registrar_auditoria
from ..database import get_db
from ..dependencies import (
    get_current_tienda,
    require_modo,
    get_current_user,
    nombre_empleado,
    object_id_or_400,
)
from ..models import (
    AnimalCreate,
    AnimalTreeOut,
    AnimalTreeNodeOut,
    LineageOut,
    LineageParentOut,
    FacturaItem,
    AnimalOut,
    AnimalSell,
    AnimalUpdate,
    CriaOut,
    CriasOut,
    InsumoCreate,
    InsumoOut,
    InsumoUpdate,
    MensajeOut,
)
from ..serializers import doc_to_api
from ..ventas_service import registrar_cobro

logger = logging.getLogger("sistema_tienda.ganado")


def _ahora() -> datetime:
    return datetime.now(timezone.utc)


def _r(valor: Any) -> float:
    return round(float(valor or 0), 2)


def _modo_livestock() -> dict[str, Any]:
    """Filtro de modo Ganado; los animales antiguos sin giro cuentan aquí."""
    return {
        "$or": [
            {"business_mode": "livestock"},
            {"business_mode": {"$exists": False}},
            {"business_mode": None},
            {"business_mode": ""},
        ]
    }


def _filtro_animales(
    tienda_id: str, extra: Optional[dict[str, Any]] = None
) -> dict[str, Any]:
    """Aísla animales por tienda y modo Ganado (sin tocar datos legados)."""
    filtro: dict[str, Any] = {
        "$and": [{"tienda_id": tienda_id}, _modo_livestock()]
    }
    if extra:
        filtro["$and"].append(extra)
    return filtro


# ---------------------------------------------------------------------------
# Animales
# ---------------------------------------------------------------------------
_animales = APIRouter(
    dependencies=[
        Depends(get_current_user),
        Depends(require_modo('livestock')),
    ]
)


def _animal_out(doc: dict[str, Any], crias: int = 0) -> AnimalOut:
    data = doc_to_api(doc) or {}
    return AnimalOut(
        id=data.get("id", ""),
        tag_id=data.get("tag_id"),
        species=data.get("species", "Borrego"),
        breed=data.get("breed", ""),
        weight_kg=_r(data.get("weight_kg", 0)),
        birth_date=data.get("birth_date"),
        photo_base64=data.get("photo_base64"),
        notes=data.get("notes"),
        status=data.get("status", "active"),
        sale_price=(
            _r(data["sale_price"]) if data.get("sale_price") is not None else None
        ),
        sold_at=data.get("sold_at"),
        buyer_name=data.get("buyer_name"),
        sale_notes=data.get("sale_notes"),
        sex=data.get("sex", "unknown"),
        mother_id=data.get("mother_id"),
        father_id=data.get("father_id"),
        next_step=data.get("next_step"),
        next_step_note=data.get("next_step_note"),
        next_step_date=data.get("next_step_date"),
        offspring_count=crias,
        created_at=data.get("created_at"),
        updated_at=data.get("updated_at"),
    )


def _cria_out(doc: dict[str, Any]) -> CriaOut:
    """Resumen de cría con foto y siguiente paso para el árbol/ficha."""
    return CriaOut(
        id=str(doc.get("_id", "")),
        tag_id=doc.get("tag_id"),
        species=doc.get("species", ""),
        breed=doc.get("breed", ""),
        sex=doc.get("sex", "unknown"),
        birth_date=doc.get("birth_date"),
        weight_kg=_r(doc.get("weight_kg", 0)),
        photo_base64=doc.get("photo_base64"),
        status=doc.get("status", "active"),
        sale_price=(
            _r(doc["sale_price"])
            if doc.get("sale_price") is not None
            else None
        ),
        next_step=doc.get("next_step"),
        next_step_note=doc.get("next_step_note"),
        next_step_date=doc.get("next_step_date"),
    )


def _nodo_arbol_out(doc: dict[str, Any], hijos: list[AnimalTreeNodeOut]) -> AnimalTreeNodeOut:
    return AnimalTreeNodeOut(
        id=str(doc.get("_id", "")),
        tag_id=doc.get("tag_id"),
        species=doc.get("species", "Borrego"),
        breed=doc.get("breed", ""),
        weight_kg=_r(doc.get("weight_kg", 0)),
        birth_date=doc.get("birth_date"),
        photo_base64=doc.get("photo_base64"),
        status=doc.get("status", "active"),
        sex=doc.get("sex", "unknown"),
        next_step=doc.get("next_step"),
        next_step_note=doc.get("next_step_note"),
        next_step_date=doc.get("next_step_date"),
        offspring_count=len(hijos),
        children=hijos,
    )


async def _conteo_crias(tienda_id: str) -> dict[str, int]:
    """Una sola agregación: crías por madre/padre."""
    pipeline = [
        {
            "$match": _filtro_animales(
                tienda_id,
                {
                    "$or": [
                        {"mother_id": {"$nin": [None, ""]}},
                        {"father_id": {"$nin": [None, ""]}},
                    ]
                },
            )
        },
        {
            "$project": {
                "ids": {
                    "$setUnion": [
                        [{"$ifNull": ["$mother_id", ""]}],
                        [{"$ifNull": ["$father_id", ""]}],
                    ]
                }
            }
        },
        {"$unwind": "$ids"},
        {"$match": {"ids": {"$ne": ""}}},
        {"$group": {"_id": "$ids", "total": {"$sum": 1}}},
    ]
    resultado = await get_db().livestock.aggregate(pipeline).to_list(None)
    return {str(fila["_id"]): int(fila.get("total", 0)) for fila in resultado}


def _nacimiento(payload: AnimalCreate) -> Optional[datetime]:
    """Fecha real o aproximada a partir de años y meses de edad."""
    if payload.birth_date is not None:
        return payload.birth_date
    if payload.edad_anios is None and payload.edad_meses is None:
        return None
    dias = (payload.edad_anios or 0) * 365 + (payload.edad_meses or 0) * 30
    return _ahora() - timedelta(days=max(dias, 0))


async def _validar_padre(
    campo: str, valor: Optional[str], tienda_id: str, propio: Optional[str] = None
) -> Optional[str]:
    """Verifica que la madre/padre exista en el rancho y no sea el mismo."""
    if valor is None or valor.strip() == "":
        return None
    if propio is not None and valor == propio:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Un animal no puede ser su propio padre o madre.",
        )
    if not ObjectId.is_valid(valor):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"{campo} inválido.",
        )
    if propio is not None:
        # Evita ciclos: el elegido no puede ser descendiente del animal,
        # siguiendo ambas ramas (madre y padre) sin repetir nodos.
        pendientes = [valor]
        visitados: set[str] = set()
        while pendientes:
            actual = pendientes.pop()
            if not actual or actual in visitados:
                continue
            visitados.add(actual)
            if actual == propio:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Eso crearía un ciclo en la genealogía.",
                )
            if not ObjectId.is_valid(actual):
                continue
            doc = await get_db().livestock.find_one(
                _filtro_animales(tienda_id, {"_id": ObjectId(actual)}),
                {"mother_id": 1, "father_id": 1},
            )
            if doc is None:
                continue
            for ancestro in (doc.get("mother_id"), doc.get("father_id")):
                if ancestro:
                    pendientes.append(str(ancestro))
    existe = await get_db().livestock.find_one(
        _filtro_animales(tienda_id, {"_id": ObjectId(valor)}), {"_id": 1}
    )
    if existe is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"{campo} no encontrado en este rancho.",
        )
    return valor


@_animales.get("", response_model=list[AnimalOut])
async def listar_ganado(
    status_filtro: Optional[str] = Query(default=None, alias="status"),
    species: Optional[str] = Query(default=None),
    tienda_id: str = Depends(get_current_tienda),
) -> list[AnimalOut]:
    """Animales del rancho con su número de crías registradas."""
    extra: dict[str, Any] = {}
    if status_filtro:
        extra["status"] = status_filtro
    if species:
        extra["species"] = species
    documentos = await (
        get_db()
        .livestock.find(_filtro_animales(tienda_id, extra))
        .sort("created_at", -1)
        .to_list(None)
    )
    crias = await _conteo_crias(tienda_id)
    return [
        _animal_out(doc, crias.get(str(doc["_id"]), 0)) for doc in documentos
    ]


@_animales.get("/{animal_id}", response_model=AnimalOut)
async def obtener_animal(
    animal_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> AnimalOut:
    oid: ObjectId = object_id_or_400(animal_id)
    documento = await get_db().livestock.find_one(
        _filtro_animales(tienda_id, {"_id": oid})
    )
    if documento is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )
    crias = await _conteo_crias(tienda_id)
    return _animal_out(documento, crias.get(animal_id, 0))


@_animales.get("/{animal_id}/offspring", response_model=CriasOut)
async def crias_de_animal(
    animal_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> CriasOut:
    """Crías donde es madre o padre (activas y vendidas, por historial)."""
    oid: ObjectId = object_id_or_400(animal_id)
    existe = await get_db().livestock.find_one(
        _filtro_animales(tienda_id, {"_id": oid}), {"_id": 1}
    )
    if existe is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )
    documentos = await (
        get_db()
        .livestock.find(
            _filtro_animales(
                tienda_id,
                {"$or": [{"mother_id": animal_id}, {"father_id": animal_id}]},
            )
        )
        .sort("birth_date", -1)
        .to_list(None)
    )
    return CriasOut(
        total=len(documentos),
        crias=[_cria_out(doc) for doc in documentos],
    )


def _parent_out(doc: dict[str, Any]) -> LineageParentOut:
    return LineageParentOut(
        id=str(doc.get("_id", "")),
        tag_id=doc.get("tag_id"),
        species=doc.get("species", ""),
        breed=doc.get("breed", ""),
        sex=doc.get("sex", "unknown"),
        birth_date=doc.get("birth_date"),
        photo_base64=doc.get("photo_base64"),
        status=doc.get("status", "active"),
        next_step=doc.get("next_step"),
        next_step_note=doc.get("next_step_note"),
        next_step_date=doc.get("next_step_date"),
    )


@_animales.get("/{animal_id}/lineage", response_model=LineageOut)
async def linaje_de_animal(
    animal_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> LineageOut:
    """Animal + madre + padre + crías en una sola llamada ligera."""
    oid: ObjectId = object_id_or_400(animal_id)
    db = get_db()
    animal = await db.livestock.find_one(
        _filtro_animales(tienda_id, {"_id": oid})
    )
    if animal is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )

    async def _parent(valor: Any) -> Optional[dict[str, Any]]:
        if not valor or not ObjectId.is_valid(str(valor)):
            return None
        return await db.livestock.find_one(
            _filtro_animales(tienda_id, {"_id": ObjectId(str(valor))})
        )

    madre = await _parent(animal.get("mother_id"))
    padre = await _parent(animal.get("father_id"))
    crias = await (
        db.livestock.find(
            _filtro_animales(
                tienda_id,
                {"$or": [{"mother_id": animal_id}, {"father_id": animal_id}]},
            )
        )
        .sort("birth_date", -1)
        .to_list(None)
    )

    crias_conteo = await _conteo_crias(tienda_id)
    return LineageOut(
        animal=_animal_out(animal, crias_conteo.get(animal_id, 0)),
        mother=_parent_out(madre) if madre else None,
        father=_parent_out(padre) if padre else None,
        offspring=[_cria_out(doc) for doc in crias],
    )


def _orden_arbol(doc: dict[str, Any]) -> tuple[str, str, str]:
    nacimiento = doc.get("birth_date")
    return (
        nacimiento.isoformat() if nacimiento else "9999",
        (doc.get("tag_id") or "").lower(),
        str(doc.get("_id", "")),
    )


@_animales.get("/{animal_id}/tree", response_model=AnimalTreeOut)
async def arbol_de_animal(
    animal_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> AnimalTreeOut:
    """Árbol de descendencia completo (raíz → crías → nietos) por ramas.

    Usa una sola lectura del rancho y las relaciones existentes
    ``mother_id`` / ``father_id`` para evitar N+1 consultas.
    """
    oid = object_id_or_400(animal_id)
    db = get_db()
    documentos = await db.livestock.find(_filtro_animales(tienda_id)).to_list(None)
    por_id = {str(doc.get("_id")): doc for doc in documentos}
    if str(oid) not in por_id:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )

    hijos_por_padre: dict[str, list[str]] = {}
    for doc in documentos:
        hijo_id = str(doc.get("_id"))
        for campo in ("mother_id", "father_id"):
            padre_id = doc.get(campo)
            if not padre_id:
                continue
            padre_id = str(padre_id)
            if padre_id == hijo_id or padre_id not in por_id:
                continue
            lista = hijos_por_padre.setdefault(padre_id, [])
            if hijo_id not in lista:
                lista.append(hijo_id)
    for lista in hijos_por_padre.values():
        lista.sort(key=lambda hijo_id: _orden_arbol(por_id[hijo_id]))

    def construir(doc: dict[str, Any], camino: frozenset[str]) -> AnimalTreeNodeOut:
        nodo_id = str(doc.get("_id"))
        hijos = [
            construir(por_id[hijo_id], camino | {hijo_id})
            for hijo_id in hijos_por_padre.get(nodo_id, [])
            if hijo_id not in camino
        ]
        return _nodo_arbol_out(doc, hijos)

    raiz_id = str(oid)
    return AnimalTreeOut(root=construir(por_id[raiz_id], frozenset({raiz_id})))


@_animales.post(
    "", response_model=AnimalOut, status_code=status.HTTP_201_CREATED
)
async def crear_animal(
    payload: AnimalCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> AnimalOut:
    madre = await _validar_padre("Madre", payload.mother_id, tienda_id)
    padre = await _validar_padre("Padre", payload.father_id, tienda_id)
    ahora = _ahora()
    documento = {
        "tienda_id": tienda_id,
        "business_mode": "livestock",
        "tag_id": (payload.tag_id or "").strip() or None,
        "species": payload.species.strip() or "Borrego",
        "breed": payload.breed.strip(),
        "weight_kg": _r(payload.weight_kg),
        "birth_date": _nacimiento(payload),
        "photo_base64": payload.photo_base64,
        "notes": payload.notes,
        "status": "active",
        "sale_price": None,
        "sold_at": None,
        "sex": payload.sex,
        "mother_id": madre,
        "father_id": padre,
        "next_step": payload.next_step,
        "next_step_note": payload.next_step_note if payload.next_step else None,
        "next_step_date": payload.next_step_date if payload.next_step else None,
        "created_at": ahora,
        "updated_at": ahora,
    }
    resultado = await get_db().livestock.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _animal_out(documento, 0)


@_animales.patch("/{animal_id}", response_model=AnimalOut)
async def actualizar_animal(
    animal_id: str,
    payload: AnimalUpdate,
    tienda_id: str = Depends(get_current_tienda),
) -> AnimalOut:
    oid: ObjectId = object_id_or_400(animal_id)
    db = get_db()
    actual = await db.livestock.find_one(
        _filtro_animales(tienda_id, {"_id": oid})
    )
    if actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )

    cambios: dict[str, Any] = {}
    campos = payload.model_fields_set
    for campo in (
        "tag_id",
        "species",
        "breed",
        "weight_kg",
        "birth_date",
        "photo_base64",
        "notes",
        "sex",
    ):
        if campo in campos:
            if campo == "sex":
                cambios[campo] = payload.sex or "unknown"
            else:
                cambios[campo] = getattr(payload, campo)
    if "mother_id" in campos:
        cambios["mother_id"] = await _validar_padre(
            "Madre", payload.mother_id, tienda_id, propio=animal_id
        )
    if "father_id" in campos:
        cambios["father_id"] = await _validar_padre(
            "Padre", payload.father_id, tienda_id, propio=animal_id
        )
    if any(
        campo in campos
        for campo in ("next_step", "next_step_note", "next_step_date")
    ):
        if "next_step" in campos:
            cambios["next_step"] = payload.next_step
        if "next_step_note" in campos:
            cambios["next_step_note"] = payload.next_step_note
        if "next_step_date" in campos:
            cambios["next_step_date"] = payload.next_step_date
        paso_final = cambios.get("next_step", actual.get("next_step"))
        if not paso_final:
            cambios["next_step"] = None
            cambios["next_step_note"] = None
            cambios["next_step_date"] = None

    if not cambios:
        crias = await _conteo_crias(tienda_id)
        return _animal_out(actual, crias.get(animal_id, 0))

    cambios["updated_at"] = _ahora()
    actualizado = await db.livestock.find_one_and_update(
        _filtro_animales(tienda_id, {"_id": oid}),
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    crias = await _conteo_crias(tienda_id)
    return _animal_out(actualizado or actual, crias.get(animal_id, 0))


@_animales.post("/{animal_id}/sell", response_model=AnimalOut)
async def vender_animal(
    animal_id: str,
    payload: AnimalSell,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> AnimalOut:
    """Finaliza el animal, guarda el precio y registra el ingreso del rancho."""
    oid: ObjectId = object_id_or_400(animal_id)
    db = get_db()
    actual = await db.livestock.find_one(
        _filtro_animales(tienda_id, {"_id": oid})
    )
    if actual is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )
    if actual.get("status") == "sold":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Este animal ya fue vendido.",
        )

    ahora = _ahora()
    fecha_venta = payload.sold_at or ahora
    precio = (
        _r(payload.sale_price) if payload.sale_price is not None else None
    )
    actualizado = await db.livestock.find_one_and_update(
        _filtro_animales(
            tienda_id, {"_id": oid, "status": {"$ne": "sold"}}
        ),
        {
            "$set": {
                "status": "sold",
                "sale_price": precio,
                "sold_at": fecha_venta,
                "buyer_name": payload.buyer_name,
                "sale_notes": payload.sale_notes,
                "updated_at": ahora,
            }
        },
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Este animal ya fue vendido.",
        )

    if precio and precio > 0:
        try:
            await registrar_cobro(
                [
                    # Renglón libre: no toca inventario de productos.
                    FacturaItem(
                        producto_id=None,
                        nombre=(
                            f"Venta ganado · {actual.get('species', '')} "
                            f"{actual.get('tag_id') or ''}".strip()
                        ),
                        cantidad=1,
                        precio_unitario=precio,
                        is_free_item=True,
                    )
                ],
                usuario_id=str(usuario["_id"]),
                tienda_id=tienda_id,
                entry_method="manual",
                created_by=nombre_empleado(usuario),
                created_by_role=str(usuario.get("role") or "owner"),
            )
        except Exception:  # noqa: BLE001 - la venta del animal ya quedó
            logger.exception("No se pudo registrar el ingreso de la venta")

    crias = await _conteo_crias(tienda_id)
    return _animal_out(actualizado, crias.get(animal_id, 0))


@_animales.delete("/{animal_id}", response_model=MensajeOut)
async def eliminar_animal(
    animal_id: str,
    usuario: dict = Depends(get_current_user),
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    oid: ObjectId = object_id_or_400(animal_id)
    eliminado = await get_db().livestock.find_one_and_delete(
        _filtro_animales(tienda_id, {"_id": oid})
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Animal no encontrado"
        )
    await registrar_auditoria(
        "delete_livestock",
        actor=usuario,
        store_id=tienda_id,
        details={
            "animal": eliminado.get("tag_id") or eliminado.get("species"),
            "animal_id": animal_id,
        },
    )
    return MensajeOut(
        ok=True,
        mensaje=(
            f"Animal '{eliminado.get('tag_id') or eliminado.get('species', '')}' "
            "eliminado"
        ),
        id=str(oid),
    )


# ---------------------------------------------------------------------------
# Pastura y almacén
# ---------------------------------------------------------------------------
_insumos = APIRouter(
    dependencies=[
        Depends(get_current_user),
        Depends(require_modo('livestock')),
    ]
)


def _insumo_out(doc: dict[str, Any]) -> InsumoOut:
    data = doc_to_api(doc) or {}
    return InsumoOut(
        id=data.get("id", ""),
        name=data.get("name", ""),
        category=data.get("category", "Pastura"),
        quantity=_r(data.get("quantity", 0)),
        unit=data.get("unit", "paca"),
        min_stock=_r(data.get("min_stock", 0)),
        updated_at=data.get("updated_at"),
    )


@_insumos.get("", response_model=list[InsumoOut])
async def listar_insumos(
    tienda_id: str = Depends(get_current_tienda),
) -> list[InsumoOut]:
    documentos = await (
        get_db().ranch_supplies.find({"tienda_id": tienda_id}).sort(
            "name", 1
        ).to_list(None)
    )
    return [_insumo_out(doc) for doc in documentos]


@_insumos.post(
    "", response_model=InsumoOut, status_code=status.HTTP_201_CREATED
)
async def crear_insumo(
    payload: InsumoCreate,
    tienda_id: str = Depends(get_current_tienda),
) -> InsumoOut:
    documento = {
        "tienda_id": tienda_id,
        "name": payload.name.strip(),
        "category": payload.category,
        "quantity": _r(payload.quantity),
        "unit": payload.unit,
        "min_stock": _r(payload.min_stock),
        "updated_at": _ahora(),
    }
    resultado = await get_db().ranch_supplies.insert_one(documento)
    documento["_id"] = resultado.inserted_id
    return _insumo_out(documento)


@_insumos.patch("/{supply_id}", response_model=InsumoOut)
async def actualizar_insumo(
    supply_id: str,
    payload: InsumoUpdate,
    tienda_id: str = Depends(get_current_tienda),
) -> InsumoOut:
    oid: ObjectId = object_id_or_400(supply_id)
    db = get_db()

    if payload.delta is not None:
        filtro: dict[str, Any] = {"_id": oid, "tienda_id": tienda_id}
        if payload.delta < 0:
            filtro["quantity"] = {"$gte": -payload.delta}
        conjunto: dict[str, Any] = {"updated_at": _ahora()}
        for campo in ("name", "category", "unit", "min_stock"):
            valor = getattr(payload, campo)
            if valor is not None:
                conjunto[campo] = valor
        actualizado = await db.ranch_supplies.find_one_and_update(
            filtro,
            {
                "$inc": {"quantity": payload.delta},
                "$set": conjunto,
            },
            return_document=ReturnDocument.AFTER,
        )
        if actualizado is None:
            existe = await db.ranch_supplies.find_one(
                {"_id": oid, "tienda_id": tienda_id}, {"_id": 1}
            )
            if existe is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail="Insumo no encontrado",
                )
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="No hay suficiente cantidad para usar.",
            )
        return _insumo_out(actualizado)

    cambios: dict[str, Any] = {}
    for campo in ("name", "category", "quantity", "unit", "min_stock"):
        valor = getattr(payload, campo)
        if valor is not None:
            cambios[campo] = valor
    if not cambios:
        documento = await db.ranch_supplies.find_one(
            {"_id": oid, "tienda_id": tienda_id}
        )
        if documento is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Insumo no encontrado",
            )
        return _insumo_out(documento)

    cambios["updated_at"] = _ahora()
    actualizado = await db.ranch_supplies.find_one_and_update(
        {"_id": oid, "tienda_id": tienda_id},
        {"$set": cambios},
        return_document=ReturnDocument.AFTER,
    )
    if actualizado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Insumo no encontrado"
        )
    return _insumo_out(actualizado)


@_insumos.delete("/{supply_id}", response_model=MensajeOut)
async def eliminar_insumo(
    supply_id: str,
    tienda_id: str = Depends(get_current_tienda),
) -> MensajeOut:
    oid: ObjectId = object_id_or_400(supply_id)
    eliminado = await get_db().ranch_supplies.find_one_and_delete(
        {"_id": oid, "tienda_id": tienda_id}
    )
    if eliminado is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Insumo no encontrado"
        )
    return MensajeOut(
        ok=True,
        mensaje=f"Insumo '{eliminado.get('name', '')}' eliminado",
        id=str(oid),
    )


router = APIRouter()
router.include_router(_animales, prefix="/livestock", tags=["Ganado"])

router_insumos = APIRouter()
router_insumos.include_router(
    _insumos, prefix="/ranch-supplies", tags=["Pastura y almacén"]
)

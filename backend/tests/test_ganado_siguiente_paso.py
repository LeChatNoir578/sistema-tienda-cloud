"""Pruebas de siguiente paso por familia y árbol de descendencia en Ganado."""

from __future__ import annotations

import unittest
from datetime import datetime, timezone
from types import SimpleNamespace
from unittest.mock import patch

from bson import ObjectId
from fastapi import HTTPException
from pydantic import ValidationError

from backend.models import AnimalCreate, AnimalUpdate
from backend.routes import ganado


class _Cursor:
    def __init__(self, docs):
        self._docs = list(docs)

    def sort(self, *_args, **_kwargs):
        return self

    async def to_list(self, _length=None):
        return list(self._docs)


class _LivestockFake:
    def __init__(self, docs=None):
        self.docs = list(docs or [])

    def _filtrar(self, query):
        tienda_id = None
        oid = None
        for cond in query.get("$and", []):
            if not isinstance(cond, dict):
                continue
            if "tienda_id" in cond:
                tienda_id = cond["tienda_id"]
            if "_id" in cond:
                oid = cond["_id"]
        resultado = []
        for doc in self.docs:
            if tienda_id is not None and doc.get("tienda_id") != tienda_id:
                continue
            if oid is not None and doc.get("_id") != oid:
                continue
            resultado.append(doc)
        return resultado

    def find(self, query, projection=None):
        return _Cursor(self._filtrar(query))

    async def find_one(self, query, projection=None):
        docs = self._filtrar(query)
        return docs[0] if docs else None

    async def insert_one(self, doc):
        nuevo = dict(doc)
        nuevo["_id"] = ObjectId()
        self.docs.append(nuevo)
        return SimpleNamespace(inserted_id=nuevo["_id"])

    async def find_one_and_update(self, query, update, return_document=None):
        doc = await self.find_one(query)
        if doc is None:
            return None
        doc.update(update.get("$set", {}))
        return doc

    def aggregate(self, _pipeline):
        conteo: dict[str, int] = {}
        for doc in self.docs:
            ids = {
                str(doc.get("mother_id") or ""),
                str(doc.get("father_id") or ""),
            }
            for valor in ids:
                if valor:
                    conteo[valor] = conteo.get(valor, 0) + 1
        return _Cursor(
            [{"_id": clave, "total": total} for clave, total in conteo.items()]
        )


def _doc(
    tag: str,
    *,
    tienda_id: str = "t1",
    mother_id: str | None = None,
    father_id: str | None = None,
    sex: str = "unknown",
    birth_date: datetime | None = None,
    next_step: str | None = None,
    next_step_note: str | None = None,
    next_step_date: datetime | None = None,
) -> dict:
    return {
        "_id": ObjectId(),
        "tienda_id": tienda_id,
        "business_mode": "livestock",
        "tag_id": tag,
        "species": "Borrego",
        "breed": "Pelibuey",
        "weight_kg": 20,
        "birth_date": birth_date,
        "status": "active",
        "sex": sex,
        "mother_id": mother_id,
        "father_id": father_id,
        "next_step": next_step,
        "next_step_note": next_step_note,
        "next_step_date": next_step_date,
        "created_at": datetime(2026, 1, 1, tzinfo=timezone.utc),
        "updated_at": datetime(2026, 1, 1, tzinfo=timezone.utc),
    }


class SiguientePasoModelosTest(unittest.TestCase):
    def test_normaliza_tipo_y_nota(self):
        payload = AnimalCreate(
            next_step="vacunacion",
            next_step_note="  refuerzo   anual  ",
            next_step_date="2027-02-15",
        )
        self.assertEqual(payload.next_step, "Vacunación")
        self.assertEqual(payload.next_step_note, "refuerzo anual")
        self.assertEqual(payload.next_step_date, datetime(2027, 2, 15))

    def test_vacio_se_convierte_en_none(self):
        payload = AnimalCreate(next_step="  ", next_step_note="   ")
        self.assertIsNone(payload.next_step)
        self.assertIsNone(payload.next_step_note)

    def test_rechaza_tipo_desconocido(self):
        with self.assertRaises(ValidationError):
            AnimalCreate(next_step="Esquila")
        with self.assertRaises(ValidationError):
            AnimalUpdate(next_step="Esquila")

    def test_actualizacion_acepta_todos_los_tipos(self):
        for tipo in ("Destete", "Vacunación", "Empadre", "Engorda", "Venta", "Otro"):
            with self.subTest(tipo=tipo):
                self.assertEqual(AnimalUpdate(next_step=tipo).next_step, tipo)


class SiguientePasoRutasTest(unittest.IsolatedAsyncioTestCase):
    async def test_crear_guarda_siguiente_paso(self):
        livestock = _LivestockFake()
        db = SimpleNamespace(livestock=livestock)
        payload = AnimalCreate(
            tag_id="M-001",
            species="Borrego",
            next_step="Destete",
            next_step_note="A las crías",
            next_step_date="2027-02-15",
        )
        with patch.object(ganado, "get_db", return_value=db):
            salida = await ganado.crear_animal(payload, tienda_id="t1")

        self.assertEqual(salida.next_step, "Destete")
        self.assertEqual(salida.next_step_note, "A las crías")
        self.assertEqual(salida.next_step_date, datetime(2027, 2, 15))
        guardado = livestock.docs[0]
        self.assertEqual(guardado["next_step"], "Destete")
        self.assertEqual(guardado["next_step_note"], "A las crías")
        self.assertEqual(guardado["next_step_date"], datetime(2027, 2, 15))

    async def test_crear_sin_paso_ignora_nota_y_fecha(self):
        livestock = _LivestockFake()
        db = SimpleNamespace(livestock=livestock)
        payload = AnimalCreate(
            tag_id="M-002",
            next_step_note="No aplica",
            next_step_date="2027-02-15",
        )
        with patch.object(ganado, "get_db", return_value=db):
            salida = await ganado.crear_animal(payload, tienda_id="t1")

        self.assertIsNone(salida.next_step)
        self.assertIsNone(salida.next_step_note)
        self.assertIsNone(salida.next_step_date)
        self.assertIsNone(livestock.docs[0]["next_step_note"])
        self.assertIsNone(livestock.docs[0]["next_step_date"])

    async def test_actualizar_asigna_y_luego_limpia_siguiente_paso(self):
        animal = _doc("M-003")
        livestock = _LivestockFake([animal])
        db = SimpleNamespace(livestock=livestock)

        with patch.object(ganado, "get_db", return_value=db):
            salida = await ganado.actualizar_animal(
                str(animal["_id"]),
                AnimalUpdate(
                    next_step="Vacunación",
                    next_step_note="  refuerzo  ",
                    next_step_date="2027-03-01",
                ),
                tienda_id="t1",
            )

        self.assertEqual(salida.next_step, "Vacunación")
        self.assertEqual(salida.next_step_note, "refuerzo")
        self.assertEqual(salida.next_step_date, datetime(2027, 3, 1))

        with patch.object(ganado, "get_db", return_value=db):
            limpio = await ganado.actualizar_animal(
                str(animal["_id"]),
                AnimalUpdate(next_step=None),
                tienda_id="t1",
            )

        self.assertIsNone(limpio.next_step)
        self.assertIsNone(limpio.next_step_note)
        self.assertIsNone(limpio.next_step_date)
        self.assertIsNone(animal["next_step_note"])
        self.assertIsNone(animal["next_step_date"])

    async def test_actualizar_otro_campo_no_borra_siguiente_paso(self):
        animal = _doc(
            "M-004",
            next_step="Engorda",
            next_step_note="Lote 2",
            next_step_date=datetime(2027, 4, 1),
        )
        livestock = _LivestockFake([animal])
        db = SimpleNamespace(livestock=livestock)

        with patch.object(ganado, "get_db", return_value=db):
            salida = await ganado.actualizar_animal(
                str(animal["_id"]),
                AnimalUpdate(weight_kg=42),
                tienda_id="t1",
            )

        self.assertEqual(salida.next_step, "Engorda")
        self.assertEqual(salida.next_step_note, "Lote 2")
        self.assertEqual(salida.next_step_date, datetime(2027, 4, 1))

    async def test_arbol_arma_ramas_y_excluye_otra_tienda(self):
        raiz = _doc(
            "Raíz",
            sex="female",
            next_step="Destete",
            next_step_date=datetime(2027, 2, 15),
        )
        cria1 = _doc(
            "Cría 1",
            mother_id=str(raiz["_id"]),
            birth_date=datetime(2025, 1, 1),
            next_step="Vacunación",
        )
        cria2 = _doc(
            "Cría 2",
            father_id=str(raiz["_id"]),
            birth_date=datetime(2025, 6, 1),
        )
        nieto = _doc(
            "Nieto",
            mother_id=str(cria1["_id"]),
            birth_date=datetime(2026, 1, 1),
        )
        ajeno = _doc(
            "Ajeno",
            tienda_id="t2",
            mother_id=str(raiz["_id"]),
        )
        livestock = _LivestockFake([raiz, cria1, cria2, nieto, ajeno])
        db = SimpleNamespace(livestock=livestock)

        with patch.object(ganado, "get_db", return_value=db):
            arbol = await ganado.arbol_de_animal(
                str(raiz["_id"]), tienda_id="t1"
            )

        self.assertEqual(arbol.root.id, str(raiz["_id"]))
        self.assertEqual(arbol.root.next_step, "Destete")
        self.assertEqual(arbol.root.offspring_count, 2)
        self.assertEqual(
            [hijo.tag_id for hijo in arbol.root.children],
            ["Cría 1", "Cría 2"],
        )
        primera = arbol.root.children[0]
        self.assertEqual(primera.next_step, "Vacunación")
        self.assertEqual(primera.offspring_count, 1)
        self.assertEqual(primera.children[0].tag_id, "Nieto")
        self.assertEqual(arbol.root.children[1].children, [])

    async def test_arbol_inexistente_responde_404(self):
        livestock = _LivestockFake([])
        db = SimpleNamespace(livestock=livestock)
        with patch.object(ganado, "get_db", return_value=db):
            with self.assertRaises(HTTPException) as ctx:
                await ganado.arbol_de_animal(str(ObjectId()), tienda_id="t1")
        self.assertEqual(ctx.exception.status_code, 404)


if __name__ == "__main__":
    unittest.main()

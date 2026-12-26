"""Aislamiento estricto de categorías por tienda."""

from __future__ import annotations

import unittest
from types import SimpleNamespace
from unittest.mock import patch

from bson import ObjectId
from fastapi import HTTPException
from pymongo.errors import DuplicateKeyError

from backend.models import CategoriaCreate
from backend.routes import categorias


class _FakeCursor:
    def __init__(self, docs):
        self.docs = list(docs)

    async def to_list(self, length=None):
        return list(self.docs)


class _FakeCategories:
    def __init__(self, docs=None):
        self.docs = list(docs or [])
        self.inserted: list[dict] = []

    @staticmethod
    def _match(doc, query):
        for clave, valor in (query or {}).items():
            if clave == "_id":
                if doc.get("_id") != valor:
                    return False
            elif doc.get(clave) != valor:
                return False
        return True

    def find(self, query, projection=None):
        return _FakeCursor(
            [doc for doc in self.docs if self._match(doc, query)]
        )

    async def find_one(self, query, *_args, **_kwargs):
        for doc in self.docs:
            if self._match(doc, query):
                return doc
        return None

    async def insert_one(self, doc):
        if any(
            existing.get("tienda_id") == doc.get("tienda_id")
            and existing.get("nombre_lower") == doc.get("nombre_lower")
            for existing in self.docs
        ):
            raise DuplicateKeyError("duplicate")
        nuevo = dict(doc)
        nuevo["_id"] = ObjectId()
        self.inserted.append(nuevo)
        self.docs.append(nuevo)
        return SimpleNamespace(inserted_id=nuevo["_id"])

    async def delete_one(self, query):
        for index, doc in enumerate(self.docs):
            if self._match(doc, query):
                self.docs.pop(index)
                return SimpleNamespace(deleted_count=1)
        return SimpleNamespace(deleted_count=0)


def _db(categories):
    return SimpleNamespace(
        categories=categories,
        productos=None,
        menu_items=None,
    )


class CategoriasAislamientoTest(unittest.IsolatedAsyncioTestCase):
    async def test_tienda_nueva_no_hereda_categorias_globales_ni_legadas(self):
        cats = _FakeCategories(
            [
                {"_id": ObjectId(), "nombre": "Bebidas", "base": True},
                {"_id": ObjectId(), "nombre": "Legada", "base": False},
                {
                    "_id": ObjectId(),
                    "nombre": "Ajena",
                    "base": False,
                    "tienda_id": str(ObjectId()),
                },
            ]
        )
        with patch.object(categorias, "get_db", return_value=_db(cats)):
            lista = await categorias.listar_categorias(tienda_id="tienda-a")
        self.assertEqual(lista, [])

    async def test_dos_tiendas_crean_bebidas_de_forma_independiente(self):
        cats = _FakeCategories(
            [{"_id": ObjectId(), "nombre": "Bebidas", "base": True}]
        )
        payload = CategoriaCreate.model_validate({"name": "Bebidas"})
        with patch.object(categorias, "get_db", return_value=_db(cats)):
            creada_a = await categorias.crear_categoria(
                payload, tienda_id="tienda-a"
            )
            creada_b = await categorias.crear_categoria(
                payload, tienda_id="tienda-b"
            )
            with self.assertRaises(HTTPException) as ctx:
                await categorias.crear_categoria(payload, tienda_id="tienda-a")
        self.assertEqual(ctx.exception.status_code, 409)
        self.assertEqual(creada_a.nombre, "Bebidas")
        self.assertEqual(creada_b.nombre, "Bebidas")
        self.assertEqual(len(cats.inserted), 2)
        for doc in cats.inserted:
            self.assertFalse(doc["base"])
            self.assertIn(doc["tienda_id"], {"tienda-a", "tienda-b"})
            self.assertEqual(doc["store_id"], doc["tienda_id"])
        with patch.object(categorias, "get_db", return_value=_db(cats)):
            lista_a = await categorias.listar_categorias(tienda_id="tienda-a")
            lista_b = await categorias.listar_categorias(tienda_id="tienda-b")
        self.assertEqual([c.id for c in lista_a], [creada_a.id])
        self.assertEqual([c.id for c in lista_b], [creada_b.id])
        self.assertTrue(all(not c.base for c in lista_a + lista_b))


if __name__ == "__main__":
    unittest.main()

"""Pruebas de eliminación de categorías (reasignación) y productos."""

from __future__ import annotations

import unittest
from types import SimpleNamespace
from unittest.mock import patch

from bson import ObjectId
from fastapi import HTTPException

from backend.routes import categorias, productos


class _CategoriasFake:
    def __init__(self, doc):
        self.doc = doc
        self.deleted = False

    async def find_one(self, query, *_args, **_kwargs):
        for clave, valor in query.items():
            if self.doc.get(clave) != valor:
                return None
        return self.doc

    async def delete_one(self, query):
        self.deleted = True
        return SimpleNamespace(deleted_count=1)


class _ColeccionFake:
    def __init__(self, docs, campo):
        self.docs = docs
        self.campo = campo
        self.filtros = []

    async def update_many(self, filtro, update):
        self.filtros.append((filtro, update))
        modificados = 0
        for doc in self.docs:
            if all(doc.get(k) == v for k, v in filtro.items()):
                doc[self.campo] = update["$set"][self.campo]
                modificados += 1
        return SimpleNamespace(modified_count=modificados)

    async def count_documents(self, filtro):
        return sum(
            1
            for doc in self.docs
            if all(doc.get(k) == v for k, v in filtro.items())
        )


class EliminarCategoriaTest(unittest.IsolatedAsyncioTestCase):
    async def test_eliminar_categoria_reasigna_productos_y_platillos(self):
        oid = ObjectId()
        cats = _CategoriasFake(
            {
                "_id": oid,
                "nombre": "Lácteos",
                "base": False,
                "tienda_id": "tienda-a",
            }
        )
        prods = _ColeccionFake(
            [
                {"tienda_id": "tienda-a", "categoria": "Lácteos"},
                {"tienda_id": "tienda-a", "categoria": "Lácteos"},
                {"tienda_id": "tienda-a", "categoria": "Bimbo"},
                {"tienda_id": "otra", "categoria": "Lácteos"},
            ],
            "categoria",
        )
        menu = _ColeccionFake(
            [{"tienda_id": "tienda-a", "category": "Lácteos"}], "category"
        )
        db = SimpleNamespace(categories=cats, productos=prods, menu_items=menu)
        with patch.object(categorias, "get_db", return_value=db):
            resultado = await categorias.eliminar_categoria(
                str(oid), tienda_id="tienda-a"
            )
        self.assertTrue(cats.deleted)
        self.assertEqual(resultado.productos_reasignados, 3)
        self.assertEqual(prods.docs[0]["categoria"], "Sin categoría")
        self.assertEqual(prods.docs[1]["categoria"], "Sin categoría")
        self.assertEqual(prods.docs[2]["categoria"], "Bimbo")
        # No toca productos de otra tienda.
        self.assertEqual(prods.docs[3]["categoria"], "Lácteos")
        self.assertEqual(menu.docs[0]["category"], "Sin categoría")
        self.assertIn("Sin categoría", resultado.mensaje)

    async def test_eliminar_categoria_global_legada_responde_404(self):
        oid = ObjectId()
        cats = _CategoriasFake(
            {"_id": oid, "nombre": "Bimbo", "base": True, "tienda_id": None}
        )
        db = SimpleNamespace(categories=cats)
        with patch.object(categorias, "get_db", return_value=db):
            with self.assertRaises(HTTPException) as ctx:
                await categorias.eliminar_categoria(
                    str(oid), tienda_id="tienda-a"
                )
        self.assertEqual(ctx.exception.status_code, 404)
        self.assertFalse(cats.deleted)

    async def test_eliminar_categoria_de_otra_tienda_responde_404(self):
        oid = ObjectId()
        cats = _CategoriasFake(
            {
                "_id": oid,
                "nombre": "Bimbo",
                "base": False,
                "tienda_id": "tienda-b",
            }
        )
        db = SimpleNamespace(categories=cats)
        with patch.object(categorias, "get_db", return_value=db):
            with self.assertRaises(HTTPException) as ctx:
                await categorias.eliminar_categoria(
                    str(oid), tienda_id="tienda-a"
                )
        self.assertEqual(ctx.exception.status_code, 404)
        self.assertFalse(cats.deleted)

    async def test_uso_categoria_ajena_o_global_responde_404(self):
        for doc in (
            {"_id": ObjectId(), "nombre": "Lácteos", "tienda_id": "tienda-b"},
            {"_id": ObjectId(), "nombre": "Bimbo", "base": True},
        ):
            with self.subTest(doc=doc):
                cats = _CategoriasFake(doc)
                prods = _ColeccionFake([], "categoria")
                menu = _ColeccionFake([], "category")
                db = SimpleNamespace(
                    categories=cats, productos=prods, menu_items=menu
                )
                with patch.object(categorias, "get_db", return_value=db):
                    with self.assertRaises(HTTPException) as ctx:
                        await categorias.uso_categoria(
                            str(doc["_id"]), tienda_id="tienda-a"
                        )
                self.assertEqual(ctx.exception.status_code, 404)

    async def test_uso_categoria_cuenta_productos_y_platillos(self):
        oid = ObjectId()
        cats = _CategoriasFake(
            {
                "_id": oid,
                "nombre": "Lácteos",
                "base": False,
                "tienda_id": "tienda-a",
            }
        )
        prods = _ColeccionFake(
            [
                {"tienda_id": "tienda-a", "categoria": "Lácteos"},
                {"tienda_id": "tienda-a", "categoria": "Lácteos"},
            ],
            "categoria",
        )
        menu = _ColeccionFake(
            [{"tienda_id": "tienda-a", "category": "Lácteos"}], "category"
        )
        db = SimpleNamespace(categories=cats, productos=prods, menu_items=menu)
        with patch.object(categorias, "get_db", return_value=db):
            uso = await categorias.uso_categoria(str(oid), tienda_id="tienda-a")
        self.assertEqual(uso.productos, 2)
        self.assertEqual(uso.platillos, 1)
        self.assertEqual(uso.total, 3)


if __name__ == "__main__":
    unittest.main()

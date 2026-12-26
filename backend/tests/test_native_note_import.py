"""Pruebas de la nota nativa de proveedor: preview y guardado en lote."""

from __future__ import annotations

import re
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bson import ObjectId
from pymongo import InsertOne, UpdateOne

from backend.models import InvoiceApplyRequest
from backend.routes import notas_proveedor as notas


class _FakeProductos:
    def __init__(self, docs):
        self.docs = docs
        self.ops = []
        self.bulk_calls = 0

    def _match(self, doc, filtro):
        for clave, valor in filtro.items():
            if clave == "tienda_id":
                if doc.get("tienda_id") != valor:
                    return False
            elif clave == "_id":
                if doc.get("_id") != valor:
                    return False
            elif isinstance(valor, dict) and "$regex" in valor:
                flags = re.IGNORECASE if valor.get("$options") == "i" else 0
                if not re.match(valor["$regex"], str(doc.get(clave) or ""), flags):
                    return False
            elif doc.get(clave) != valor:
                return False
        return True

    async def find_one(self, filtro, *_args, **_kwargs):
        for doc in self.docs:
            if self._match(doc, filtro):
                return doc
        return None

    async def bulk_write(self, ops, ordered=False):
        self.bulk_calls += 1
        self.ops.extend(ops)
        return SimpleNamespace(inserted_count=0, modified_count=0)

    async def update_one(self, *_args, **_kwargs):
        raise AssertionError("aplicar_nota debe usar bulk_write, no update_one")

    async def insert_many(self, *_args, **_kwargs):
        raise AssertionError("aplicar_nota debe usar bulk_write, no insert_many")


class _FakeFacturas:
    def __init__(self):
        self.docs = []

    async def insert_one(self, doc):
        self.docs.append(doc)
        return SimpleNamespace(inserted_id=ObjectId())


class _FakeDb:
    def __init__(self, productos):
        self.productos = productos
        self.supplier_invoices = _FakeFacturas()


class PrevisualizarNotaNativaTests(unittest.IsolatedAsyncioTestCase):
    async def test_preview_nativo_lee_campos_y_empareja_por_codigo_o_nombre(self):
        oid_codigo = ObjectId()
        oid_nombre = ObjectId()
        productos = [
            {
                "_id": oid_codigo,
                "nombre": "Nombre anterior",
                "codigo_barras": "7501234567890",
            },
            {"_id": oid_nombre, "nombre": "Galletas Marías"},
        ]
        datos = {
            "_importado": True,
            "supplier": "Distribuidora",
            "items": [
                {
                    "nombre": "Coca 600",
                    "cantidad": 12,
                    "precio_compra": 10,
                    "precio_venta": 15,
                    "codigo_barras": "7501234567890",
                    "categoria": "Coca-Cola",
                },
                {
                    "nombre": "Galletas Marías",
                    "cantidad": 8,
                    "precio_compra": 5,
                    "precio_venta": None,
                    "categoria": "Galletas Gamesa",
                },
                {
                    "nombre": "Producto nuevo",
                    "cantidad": 2,
                    "precio_compra": 4,
                    "precio_venta": 6,
                    "codigo_barras": "999",
                    "categoria": "Novedades",
                },
            ],
        }
        with (
            patch.object(
                notas, "_tienda_precios", new=AsyncMock(return_value=(1.22, False))
            ),
            patch.object(notas, "_productos", new=AsyncMock(return_value=productos)),
        ):
            resultado = await notas._armar_lectura(datos, "tienda1", "retail")

        self.assertEqual(resultado.supplier, "Distribuidora")
        self.assertEqual(len(resultado.items), 3)
        coca, galletas, nuevo = resultado.items
        self.assertEqual(coca.name, "Coca 600")
        self.assertEqual(coca.quantity, 12)
        self.assertEqual(coca.unit_cost, 10)
        self.assertEqual(coca.sale_price, 15)
        self.assertEqual(coca.barcode, "7501234567890")
        self.assertEqual(coca.category, "Coca-Cola")
        self.assertEqual(coca.matched_product_id, str(oid_codigo))
        self.assertEqual(coca.action, "update")
        self.assertEqual(galletas.matched_product_id, str(oid_nombre))
        self.assertEqual(galletas.sale_price, 6.1)  # 5 * 1.22
        self.assertEqual(galletas.action, "update")
        self.assertIsNone(nuevo.matched_product_id)
        self.assertEqual(nuevo.action, "create")


class AplicarNotaBulkTests(unittest.IsolatedAsyncioTestCase):
    async def _aplicar(self, items, docs):
        productos = _FakeProductos(docs)
        db = _FakeDb(productos)
        payload = InvoiceApplyRequest.model_validate(
            {"proveedor": "Distribuidora", "items": items}
        )
        with (
            patch.object(notas, "get_db", return_value=db),
            patch.object(notas, "registrar_auditoria", new=AsyncMock()),
            patch.object(notas, "nombre_empleado", return_value="Cajero"),
        ):
            resultado = await notas.aplicar_nota(
                payload, tienda_id="tienda1", modo="retail", usuario={}
            )
        return resultado, productos, db

    async def test_bulk_write_suma_stock_actualiza_precio_y_crea_categoria(self):
        existente_codigo = {
            "_id": ObjectId(),
            "tienda_id": "tienda1",
            "nombre": "Coca 600",
            "codigo_barras": "7501",
            "cantidad": 3,
            "precio_venta": 10.0,
            "categoria": "Coca-Cola",
            "modulo": "retail",
        }
        existente_nombre = {
            "_id": ObjectId(),
            "tienda_id": "tienda1",
            "nombre": "Galletas Marías",
            "codigo_barras": None,
            "cantidad": 1,
            "precio_venta": 6.0,
            "categoria": "Galletas Gamesa",
            "modulo": "retail",
        }
        otros = {
            "_id": ObjectId(),
            "tienda_id": "otra",
            "nombre": "Coca 600",
            "cantidad": 99,
        }
        items = [
            {
                "nombre": "Coca 600",
                "cantidad": 12,
                "precio_compra": 10,
                "precio_venta": 15,
                "codigo_barras": "7501",
                "categoria": "Coca-Cola",
            },
            {
                "nombre": "Galletas Marías",
                "cantidad": 2,
                "precio_compra": 5,
                "precio_venta": 6,  # mismo precio: no debe reescribirlo
            },
            {
                "nombre": "Producto nuevo",
                "cantidad": 4,
                "precio_compra": 2,
                "precio_venta": 3.5,
                "codigo_barras": "9999",
                "categoria": "Novedades",
            },
        ]

        resultado, productos, db = await self._aplicar(
            items, [existente_codigo, existente_nombre, otros]
        )

        self.assertEqual(resultado.updated_count, 2)
        self.assertEqual(resultado.created_count, 1)
        self.assertEqual(resultado.saved_count, 3)
        self.assertEqual(len(db.supplier_invoices.docs), 1)
        self.assertEqual(productos.bulk_calls, 1)
        self.assertEqual(len(productos.ops), 3)
        self.assertIsInstance(productos.ops[0], UpdateOne)
        self.assertIsInstance(productos.ops[1], UpdateOne)
        self.assertIsInstance(productos.ops[2], InsertOne)

        op_coca = productos.ops[0]._doc
        self.assertEqual(op_coca["$inc"], {"cantidad": 12})
        self.assertEqual(op_coca["$set"]["precio_venta"], 15.0)
        self.assertEqual(productos.ops[0]._filter["_id"], existente_codigo["_id"])

        op_galletas = productos.ops[1]._doc
        self.assertEqual(op_galletas["$inc"], {"cantidad": 2})
        self.assertNotIn("precio_venta", op_galletas["$set"])

        nuevo = productos.ops[2]._doc
        self.assertEqual(nuevo["nombre"], "Producto nuevo")
        self.assertEqual(nuevo["cantidad"], 4)
        self.assertEqual(nuevo["precio_venta"], 3.5)
        self.assertEqual(nuevo["codigo_barras"], "9999")
        self.assertEqual(nuevo["categoria"], "Novedades")
        self.assertEqual(nuevo["tienda_id"], "tienda1")


if __name__ == "__main__":
    unittest.main()

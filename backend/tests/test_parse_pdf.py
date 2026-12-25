"""Pruebas del endpoint POST /invoices/parse-pdf (lectura de PDF)."""

from __future__ import annotations

import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from fastapi import HTTPException

from backend.models import InvoiceParseOut
from backend.routes import notas_proveedor as notas


TEXTO_MALIFE = """Nota de Pedido / Entrega
Nombre del Proveedor: Dental Supply
Fecha: 2026-12-23
Folio: NP-20261223-001
Cantidad Producto Precio Unitario Precio Sugerido Subtotal
2 Colgate 900g $23.00 $34.00 $46.00
10 Coca 600 $13.00 - $130.00
Total general: $176.00
"""


class FakeFile:
    def __init__(self, contenido, filename="nota.pdf", content_type="application/pdf"):
        self.contenido = contenido
        self.filename = filename
        self.content_type = content_type

    async def read(self):
        return self.contenido


def _archivo_pdf(contenido=b"%PDF-1.4 fake", **kwargs):
    return FakeFile(
        contenido,
        filename=kwargs.get("filename", "nota.pdf"),
        content_type=kwargs.get("content_type", "application/pdf"),
    )


class ExtraerTextoPdfTests(unittest.TestCase):
    def test_es_nota_malife_detecta_la_tabla(self):
        self.assertTrue(notas._es_nota_malife(TEXTO_MALIFE))
        self.assertFalse(notas._es_nota_malife("Dos colgate de 900 g, unitario 23"))

    def test_extrae_supplier_y_items_de_la_tabla_malife(self):
        self.assertEqual(notas._extraer_supplier_malife(TEXTO_MALIFE), "Dental Supply")
        items = notas._extraer_items_malife(TEXTO_MALIFE)
        self.assertEqual(len(items), 2)
        self.assertEqual(items[0]["name"], "Colgate 900g")
        self.assertEqual(items[0]["quantity"], 2.0)
        self.assertEqual(items[0]["unit_cost"], 23.0)
        self.assertEqual(items[0]["suggested_price"], 34.0)
        self.assertEqual(items[0]["subtotal"], 46.0)
        self.assertEqual(items[1]["name"], "Coca 600")
        self.assertEqual(items[1]["quantity"], 10.0)
        self.assertIsNone(items[1]["suggested_price"])
        self.assertEqual(items[1]["subtotal"], 130.0)

    def test_extrae_texto_pdf(self):
        with patch.object(
            notas,
            "_extraer_texto_pdf",
            new=AsyncMock(return_value=TEXTO_MALIFE),
        ):
            import asyncio

            async def run():
                return await notas._extraer_texto_pdf(b"pdf")

            texto = asyncio.run(run())
        self.assertIn("Nombre del Proveedor: Dental Supply", texto)
        self.assertIn("Colgate 900g", texto)


class EndpointParsePdfTests(unittest.IsolatedAsyncioTestCase):
    async def test_pdf_de_malife_se_extrae_sin_groq(self):
        esperado = InvoiceParseOut(
            supplier="Dental Supply",
            multiplier=1.22,
            round_sale_price=False,
            items=[],
        )
        with (
            patch.object(
                notas,
                "_extraer_texto_pdf",
                new=AsyncMock(return_value=TEXTO_MALIFE),
            ),
            patch.object(
                notas, "_armar_lectura", new=AsyncMock(return_value=esperado)
            ) as armar,
        ):
            resultado = await notas.parsear_nota_pdf(
                file=_archivo_pdf(), tienda_id="tienda1", modo="retail"
            )
        self.assertEqual(resultado.supplier, "Dental Supply")
        self.assertTrue(armar.await_count >= 1)

    async def test_pdf_con_texto_libre_pasa_a_groq(self):
        async def fake_interpretar(texto, tienda_id, modo):
            return InvoiceParseOut(items=[])

        with (
            patch.object(
                notas,
                "_extraer_texto_pdf",
                new=AsyncMock(return_value="Dos colgate de 900 g, unitario 23"),
            ),
            patch.object(
                notas,
                "_interpretarTexto",
                new=AsyncMock(side_effect=fake_interpretar),
            ) as interpreta,
        ):
            resultado = await notas.parsear_nota_pdf(
                file=_archivo_pdf(), tienda_id="tienda1", modo="retail"
            )
        self.assertIsNotNone(resultado)
        self.assertEqual(interpreta.await_count, 1)

    async def test_pdf_sin_texto_da_error_claro(self):
        with patch.object(
            notas,
            "_extraer_texto_pdf",
            new=AsyncMock(return_value="   "),
        ):
            with self.assertRaises(HTTPException) as ctx:
                await notas.parsear_nota_pdf(
                    file=_archivo_pdf(), tienda_id="tienda1", modo="retail"
                )
        self.assertEqual(ctx.exception.status_code, 422)
        self.assertIn("no tiene texto extraíble", ctx.exception.detail)

    async def test_archivo_no_pdf_rechazado(self):
        with self.assertRaises(HTTPException) as ctx:
            await notas.parsear_nota_pdf(
                file=_archivo_pdf(
                    filename="nota.txt", content_type="text/plain"
                ),
                tienda_id="tienda1",
                modo="retail",
            )
        self.assertEqual(ctx.exception.status_code, 415)

    async def test_pdf_demasiado_grande(self):
        from backend.routes.notas_proveedor import MAX_PDF_BYTES

        contenido = b"%PDF-1.4 " + b"x" * (MAX_PDF_BYTES)
        with self.assertRaises(HTTPException) as ctx:
            await notas.parsear_nota_pdf(
                file=_archivo_pdf(contenido), tienda_id="tienda1", modo="retail"
            )
        self.assertEqual(ctx.exception.status_code, 413)


if __name__ == "__main__":
    unittest.main()

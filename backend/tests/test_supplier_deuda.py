"""Campos de cuentas por pagar en proveedores (monto, fecha y nota)."""

import unittest

from backend.models import SupplierCreate, SupplierOut, SupplierUpdate


class TestSupplierDeuda(unittest.TestCase):
    def test_supplier_create_usa_valores_por_defecto(self):
        payload = {
            "name": "Proveedor X",
            "next_visit_date": "2026-12-01T00:00:00",
        }
        modelo = SupplierCreate(**payload)
        self.assertEqual(modelo.monto_por_pagar, 0.0)
        self.assertIsNone(modelo.fecha_proximo_pago)
        self.assertIsNone(modelo.nota_deuda)

    def test_supplier_create_acepta_deuda(self):
        payload = {
            "name": "Proveedor X",
            "next_visit_date": "2026-12-01T00:00:00",
            "monto_por_pagar": 150.5,
            "fecha_proximo_pago": "2026-12-20T00:00:00",
            "nota_deuda": "Falta el pago de noviembre",
        }
        modelo = SupplierCreate(**payload)
        self.assertEqual(modelo.monto_por_pagar, 150.5)
        self.assertIsNotNone(modelo.fecha_proximo_pago)
        self.assertEqual(modelo.nota_deuda, "Falta el pago de noviembre")

    def test_supplier_out_tiene_defaults_amigables(self):
        salida = SupplierOut(
            id="1",
            name="Proveedor X",
            next_visit_date="2026-12-01T00:00:00",
        )
        self.assertEqual(salida.monto_por_pagar, 0.0)
        self.assertIsNone(salida.fecha_proximo_pago)
        self.assertIsNone(salida.nota_deuda)

    def test_supplier_update_es_parcial(self):
        actual = SupplierUpdate()
        self.assertIsNone(actual.monto_por_pagar)
        self.assertIsNone(actual.fecha_proximo_pago)
        self.assertIsNone(actual.nota_deuda)

        parcial = SupplierUpdate(monto_por_pagar=0.0)
        self.assertEqual(parcial.monto_por_pagar, 0.0)
        self.assertIsNone(parcial.fecha_proximo_pago)

if __name__ == "__main__":
    unittest.main()

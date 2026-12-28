"""Pruebas de configuración multi-país de la tienda."""

from __future__ import annotations

import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bson import ObjectId
from pydantic import ValidationError

from backend import countries
from backend.models import (
    AdminCountryUpdate,
    AdminTiendaOut,
    RegisterRequest,
    StoreSettingsUpdate,
)
from backend.routes import admin as admin_routes
from backend.routes import auth as auth_routes


class CountryDefaultsTest(unittest.TestCase):
    def test_valores_por_pais_soportado(self):
        esperado = {
            "MX": ("MXN", "$", "52", "America/Mexico_City"),
            "GT": ("GTQ", "Q", "502", "America/Guatemala"),
            "SV": ("USD", "$", "503", "America/El_Salvador"),
            "HN": ("HNL", "L", "504", "America/Tegucigalpa"),
            "CR": ("CRC", "₡", "506", "America/Costa_Rica"),
            "PA": ("USD", "$", "507", "America/Panama"),
            "NI": ("NIO", "C$", "505", "America/Managua"),
        }
        self.assertEqual(set(countries.COUNTRY_CODES), set(esperado))
        for codigo, (moneda, simbolo, lada, zona) in esperado.items():
            with self.subTest(country=codigo):
                base = countries.defaults_country(codigo)
                self.assertEqual(base["currency_code"], moneda)
                self.assertEqual(base["currency_symbol"], simbolo)
                self.assertEqual(base["country_phone_code"], lada)
                self.assertEqual(base["timezone"], zona)

    def test_documento_antiguo_sin_country_se_lee_como_mx(self):
        regional = countries.regionales_de_tienda(
            {"language": "es", "currency_symbol": "$"}
        )
        self.assertEqual(regional["country"], "MX")
        self.assertEqual(regional["currency_code"], "MXN")
        self.assertEqual(regional["country_phone_code"], "52")
        self.assertEqual(regional["timezone"], "America/Mexico_City")

    def test_country_invalido_se_normaliza_a_mx(self):
        self.assertEqual(countries.normalizar_country("xx"), "MX")
        self.assertEqual(countries.normalizar_country(None), "MX")
        self.assertEqual(countries.normalizar_country(" cr "), "CR")

    def test_registro_usa_mx_por_defecto_y_acepta_codigo_iso(self):
        req = RegisterRequest(
            username="tienda",
            password="123456",
            nombre_tienda="Mi Tienda",
            business_mode="retail",
        )
        self.assertEqual(req.country, "MX")
        gt = RegisterRequest(
            username="tienda-gt",
            password="123456",
            nombre_tienda="Mi Tienda",
            business_mode="retail",
            country="gt",
        )
        self.assertEqual(gt.country, "GT")

    def test_registro_rechaza_pais_no_soportado(self):
        with self.assertRaises(ValidationError):
            RegisterRequest(
                username="tienda",
                password="123456",
                nombre_tienda="Mi Tienda",
                business_mode="retail",
                country="AR",
            )

    def test_settings_y_admin_validan_country(self):
        self.assertEqual(StoreSettingsUpdate(country="cr").country, "CR")
        self.assertEqual(AdminCountryUpdate(country="pa").country, "PA")
        self.assertEqual(StoreSettingsUpdate(country="ni").country, "NI")
        self.assertEqual(StoreSettingsUpdate(currency_code="NIO").currency_code, "NIO")
        with self.assertRaises(ValidationError):
            StoreSettingsUpdate(country="ZZ")


class _Negocios:
    def __init__(self, doc):
        self.doc = doc
        self.cambios = None

    async def find_one(self, query, projection=None):
        return self.doc

    async def find_one_and_update(self, query, update, return_document=None):
        self.cambios = update["$set"]
        self.doc = {**self.doc, **self.cambios}
        return self.doc


class CountryRoutesTest(unittest.IsolatedAsyncioTestCase):
    async def test_settings_cambia_pais_y_sincroniza_regionales(self):
        oid = ObjectId()
        doc = {
            "_id": oid,
            "nombre": "Mi Tienda",
            "country": "MX",
            "currency_code": "MXN",
            "currency_symbol": "$",
            "country_phone_code": "52",
            "timezone": "America/Mexico_City",
            "subscription_status": "lifetime",
        }
        negocios = _Negocios(doc)
        db = SimpleNamespace(
            negocios=negocios,
            productos=SimpleNamespace(
                count_documents=AsyncMock(return_value=0),
                find_one=AsyncMock(return_value=None),
            ),
            ventas_cuentas=SimpleNamespace(count_documents=AsyncMock(return_value=0)),
            usuarios=SimpleNamespace(count_documents=AsyncMock(return_value=0)),
        )
        from backend.routes import tienda as tienda_routes

        with (
            patch.object(tienda_routes, "get_db", return_value=db),
            patch.object(
                tienda_routes,
                "datos_suscripcion",
                new=AsyncMock(
                    return_value={
                        "subscription_status": "lifetime",
                        "free_item_limit": 10,
                        "subscription_expires_at": None,
                        "subscription_record_count": 0,
                    }
                ),
            ),
        ):
            salida = await tienda_routes.cambiar_settings(
                StoreSettingsUpdate(country="CR"),
                tienda_id=str(oid),
                usuario={"role": "owner"},
            )
        self.assertEqual(negocios.cambios["country"], "CR")
        self.assertEqual(negocios.cambios["currency_code"], "CRC")
        self.assertEqual(negocios.cambios["currency_symbol"], "₡")
        self.assertEqual(negocios.cambios["country_phone_code"], "506")
        self.assertEqual(negocios.cambios["timezone"], "America/Costa_Rica")
        self.assertEqual(salida["country"], "CR")
        self.assertEqual(salida["currency_code"], "CRC")
        self.assertEqual(salida["currency_symbol"], "₡")

    async def test_settings_deriva_moneda_del_pais_aunque_llegue_otra(self):
        oid = ObjectId()
        doc = {"_id": oid, "nombre": "Tienda NI", "country": "MX"}
        negocios = _Negocios(doc)
        db = SimpleNamespace(
            negocios=negocios,
            productos=SimpleNamespace(
                count_documents=AsyncMock(return_value=0),
                find_one=AsyncMock(return_value=None),
            ),
            ventas_cuentas=SimpleNamespace(count_documents=AsyncMock(return_value=0)),
            usuarios=SimpleNamespace(count_documents=AsyncMock(return_value=0)),
        )
        from backend.routes import tienda as tienda_routes

        with (
            patch.object(tienda_routes, "get_db", return_value=db),
            patch.object(
                tienda_routes,
                "datos_suscripcion",
                new=AsyncMock(
                    return_value={
                        "subscription_status": "lifetime",
                        "free_item_limit": 10,
                        "subscription_expires_at": None,
                        "subscription_record_count": 0,
                    }
                ),
            ),
        ):
            salida = await tienda_routes.cambiar_settings(
                StoreSettingsUpdate(
                    country="NI",
                    currency_code="USD",
                    currency_symbol="Q",
                ),
                tienda_id=str(oid),
                usuario={"role": "owner"},
            )
        self.assertEqual(negocios.cambios["country"], "NI")
        self.assertEqual(negocios.cambios["currency_code"], "NIO")
        self.assertEqual(negocios.cambios["currency_symbol"], "C$")
        self.assertEqual(negocios.cambios["country_phone_code"], "505")
        self.assertEqual(negocios.cambios["timezone"], "America/Managua")
        self.assertEqual(salida["currency_code"], "NIO")
        self.assertEqual(salida["currency_symbol"], "C$")

    async def test_admin_cambia_pais_y_registra_auditoria(self):
        oid = ObjectId()
        doc = {"_id": oid, "nombre": "Tienda GT", "country": "MX"}
        negocios = _Negocios(doc)
        db = SimpleNamespace(
            negocios=negocios,
            productos=SimpleNamespace(count_documents=AsyncMock(return_value=0)),
            ventas_cuentas=SimpleNamespace(
                count_documents=AsyncMock(return_value=0)
            ),
            usuarios=SimpleNamespace(count_documents=AsyncMock(return_value=0)),
        )
        audit = AsyncMock()
        with (
            patch.object(admin_routes, "get_db", return_value=db),
            patch.object(admin_routes, "registrar_auditoria", new=audit),
            patch.object(
                admin_routes,
                "_owner_de_tienda",
                new=AsyncMock(return_value=None),
            ),
        ):
            salida = await admin_routes.cambiar_pais(
                str(oid),
                AdminCountryUpdate(country="gt"),
                admin={"username": "root"},
            )
        self.assertIsInstance(salida, AdminTiendaOut)
        self.assertEqual(salida.country, "GT")
        self.assertEqual(negocios.cambios["currency_code"], "GTQ")
        self.assertEqual(negocios.cambios["currency_symbol"], "Q")
        audit.assert_awaited_once()
        self.assertEqual(audit.await_args.args[0], "country_changed")
        self.assertEqual(audit.await_args.kwargs["details"], {"country": "GT"})

    async def test_registro_guarda_country_y_defaults(self):
        db = SimpleNamespace(
            usuarios=SimpleNamespace(
                find_one=AsyncMock(return_value=None),
                insert_one=AsyncMock(return_value=SimpleNamespace(inserted_id=ObjectId())),
            ),
            negocios=SimpleNamespace(
                insert_one=AsyncMock(),
                delete_one=AsyncMock(),
            ),
        )
        with (
            patch.object(auth_routes, "get_db", return_value=db),
            patch.object(auth_routes, "hash_password", return_value="hash"),
            patch.object(auth_routes, "create_access_token", return_value="tok"),
        ):
            salida = await auth_routes.register(
                RegisterRequest(
                    username="nuevo",
                    password="123456",
                    nombre_tienda="Pulpería CR",
                    business_mode="retail",
                    country="CR",
                )
            )
        doc = db.negocios.insert_one.await_args.args[0]
        self.assertEqual(doc["country"], "CR")
        self.assertEqual(doc["currency_code"], "CRC")
        self.assertEqual(doc["currency_symbol"], "₡")
        self.assertEqual(doc["country_phone_code"], "506")
        self.assertEqual(doc["timezone"], "America/Costa_Rica")
        self.assertEqual(salida.country, "CR")
        self.assertEqual(salida.currency_code, "CRC")
        self.assertEqual(salida.currency_symbol, "₡")


if __name__ == "__main__":
    unittest.main()

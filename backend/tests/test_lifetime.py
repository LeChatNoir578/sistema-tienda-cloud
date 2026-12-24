"""Pruebas del blindaje de suscripciones vitalicias (``lifetime``)."""

from __future__ import annotations

import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bson import ObjectId
from fastapi import HTTPException

from backend.routes import admin as admin_routes
from backend.suscripciones import (
    SuscripcionError,
    check_store_write_access,
    datos_suscripcion,
    estado_efectivo,
)

PASADO = datetime.now(timezone.utc) - timedelta(days=10)
FUTURO = datetime.now(timezone.utc) + timedelta(days=10)


class FakeRequest:
    def __init__(self, method: str = "POST", path: str = "/api/v1/productos"):
        self.method = method
        self.url = SimpleNamespace(path=path)


class FakeCollection:
    def __init__(self, doc=None):
        self.doc = doc
        self.updates: list[tuple[dict, dict]] = []
        self.update_calls = 0

    async def find_one(self, query, projection=None):
        return self.doc

    async def update_one(self, query, update):
        self.updates.append((query, update))
        self.update_calls += 1

    async def find_one_and_update(self, query, update, return_document=None):
        self.updates.append((query, update))
        self.update_calls += 1
        return None

    async def count_documents(self, query):
        return 0


class FakeDB:
    def __init__(self, doc=None):
        self.negocios = FakeCollection(doc)


class EstadoEfectivoTest(unittest.TestCase):
    def test_lifetime_ignora_fecha_vencida(self):
        self.assertEqual(
            estado_efectivo(
                {
                    "subscription_status": "lifetime",
                    "subscription_expires_at": PASADO,
                }
            ),
            "lifetime",
        )

    def test_lifetime_no_depende_de_fecha(self):
        for valor in (None, PASADO, FUTURO, "fecha-invalida"):
            with self.subTest(valor=valor):
                self.assertEqual(
                    estado_efectivo(
                        {
                            "subscription_status": "lifetime",
                            "subscription_expires_at": valor,
                        }
                    ),
                    "lifetime",
                )

    def test_active_vencido_sigue_venciendo(self):
        self.assertEqual(
            estado_efectivo(
                {
                    "subscription_status": "active",
                    "subscription_expires_at": PASADO,
                }
            ),
            "expired",
        )

    def test_active_vigente_permanece_active(self):
        self.assertEqual(
            estado_efectivo(
                {
                    "subscription_status": "active",
                    "subscription_expires_at": FUTURO,
                }
            ),
            "active",
        )

    def test_preview_se_respeta(self):
        self.assertEqual(
            estado_efectivo({"subscription_status": "preview"}), "preview"
        )


class DatosSuscripcionTest(unittest.IsolatedAsyncioTestCase):
    async def test_lifetime_no_expone_vencimiento_ni_dias(self):
        datos = await datos_suscripcion(
            {
                "subscription_status": "lifetime",
                "subscription_expires_at": PASADO,
                "free_item_limit": 10,
            }
        )
        self.assertEqual(datos["subscription_status"], "lifetime")
        self.assertIsNone(datos["subscription_expires_at"])
        self.assertIsNone(datos["days_remaining"])

    async def test_active_vencido_refleja_estado_y_fecha(self):
        datos = await datos_suscripcion(
            {
                "subscription_status": "active",
                "subscription_expires_at": PASADO,
            }
        )
        self.assertEqual(datos["subscription_status"], "expired")
        self.assertIsNotNone(datos["subscription_expires_at"])
        self.assertLess(datos["days_remaining"], 0)


class CheckStoreWriteAccessTest(unittest.IsolatedAsyncioTestCase):
    async def test_lifetime_con_fecha_vencida_nunca_responde_402_ni_escribe(
        self,
    ):
        oid = ObjectId()
        doc = {
            "_id": oid,
            "subscription_status": "lifetime",
            "subscription_expires_at": PASADO,
        }
        db = FakeDB(doc)
        usuario = {"tienda_id": str(oid)}
        for method in ("GET", "POST", "PATCH", "PUT", "DELETE"):
            with self.subTest(method=method):
                with patch(
                    "backend.suscripciones.get_db", return_value=db
                ):
                    await check_store_write_access(
                        usuario, FakeRequest(method), "owner"
                    )
        self.assertEqual(db.negocios.update_calls, 0)
        self.assertEqual(db.negocios.updates, [])

    async def test_lifetime_sin_fecha_tampoco_recibe_402(self):
        oid = ObjectId()
        db = FakeDB({"_id": oid, "subscription_status": "lifetime"})
        with patch("backend.suscripciones.get_db", return_value=db):
            await check_store_write_access(
                {"tienda_id": str(oid)}, FakeRequest("POST"), "owner"
            )
        self.assertEqual(db.negocios.update_calls, 0)

    async def test_preview_si_recibe_402_en_escritura(self):
        oid = ObjectId()
        db = FakeDB({"_id": oid, "subscription_status": "preview"})
        with patch("backend.suscripciones.get_db", return_value=db):
            with self.assertRaises(SuscripcionError) as ctx:
                await check_store_write_access(
                    {"tienda_id": str(oid)}, FakeRequest("POST"), "owner"
                )
        self.assertEqual(ctx.exception.status_code, 402)
        self.assertEqual(
            ctx.exception.payload,
            {"detail": "subscription_required", "status": "preview"},
        )

    async def test_preview_y_expired_pueden_consultar_agente_pero_no_confirmar(
        self,
    ):
        for estado in ("preview", "expired"):
            with self.subTest(estado=estado):
                oid = ObjectId()
                db = FakeDB(
                    {"_id": oid, "subscription_status": estado}
                )
                usuario = {"tienda_id": str(oid)}
                with patch("backend.suscripciones.get_db", return_value=db):
                    await check_store_write_access(
                        usuario,
                        FakeRequest("POST", "/api/v1/voice/agent"),
                        "owner",
                    )
                    with self.assertRaises(SuscripcionError) as ctx:
                        await check_store_write_access(
                            usuario,
                            FakeRequest(
                                "POST", "/api/v1/voice/agent/confirm"
                            ),
                            "owner",
                        )
                self.assertEqual(ctx.exception.status_code, 402)
                self.assertEqual(
                    ctx.exception.payload,
                    {
                        "detail": "subscription_required",
                        "status": estado,
                    },
                )

    async def test_active_vencido_se_marca_expired_y_da_402(self):
        oid = ObjectId()
        doc = {
            "_id": oid,
            "subscription_status": "active",
            "subscription_expires_at": PASADO,
        }
        db = FakeDB(doc)
        with patch("backend.suscripciones.get_db", return_value=db):
            with self.assertRaises(SuscripcionError) as ctx:
                await check_store_write_access(
                    {"tienda_id": str(oid)}, FakeRequest("POST"), "owner"
                )
        self.assertEqual(ctx.exception.status_code, 402)
        self.assertEqual(ctx.exception.payload["status"], "expired")
        self.assertEqual(db.negocios.update_calls, 1)
        self.assertEqual(
            db.negocios.updates[0][1]["$set"]["subscription_status"],
            "expired",
        )


class AdminLifetimeTest(unittest.IsolatedAsyncioTestCase):
    async def test_expirar_plan_rechaza_lifetime(self):
        oid = ObjectId()
        db = FakeDB(
            {
                "_id": oid,
                "subscription_status": "lifetime",
                "subscription_expires_at": PASADO,
            }
        )
        with patch.object(admin_routes, "get_db", return_value=db):
            with self.assertRaises(HTTPException) as ctx:
                await admin_routes.expirar_plan(
                    str(oid), admin={"username": "root"}
                )
        self.assertEqual(ctx.exception.status_code, 409)
        self.assertEqual(db.negocios.update_calls, 0)

    async def test_activar_plan_con_dias_preserva_lifetime(self):
        oid = ObjectId()
        tienda = {
            "_id": oid,
            "nombre": "Mi Tienda",
            "subscription_status": "lifetime",
            "subscription_expires_at": PASADO,
        }
        cambios: dict = {}

        class Negocios:
            async def find_one(self, query):
                return tienda

            async def find_one_and_update(
                self, query, update, return_document=None
            ):
                cambios.update(update["$set"])
                return {**tienda, **update["$set"]}

        db = SimpleNamespace(negocios=Negocios())
        with (
            patch.object(admin_routes, "get_db", return_value=db),
            patch.object(
                admin_routes,
                "contar_registros",
                new=AsyncMock(return_value=0),
            ),
            patch.object(
                admin_routes,
                "registrar_auditoria",
                new=AsyncMock(),
            ),
        ):
            salida = await admin_routes.activar_plan(
                str(oid),
                admin_routes.AdminPlanAccion(days=30),
                admin={"username": "root"},
            )
        self.assertEqual(cambios["subscription_status"], "lifetime")
        self.assertIsNone(cambios["subscription_expires_at"])
        self.assertEqual(salida.subscription_status, "lifetime")
        self.assertIsNone(salida.subscription_expires_at)
        self.assertIsNone(salida.days_remaining)


if __name__ == "__main__":
    unittest.main()

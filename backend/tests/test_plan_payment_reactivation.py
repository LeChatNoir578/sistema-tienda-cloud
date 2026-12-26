"""Pruebas: marcar un plan como pagado y vigente quita solo lectura/exploración."""

from __future__ import annotations

import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, patch

from bson import ObjectId

from backend.routes import admin as admin_routes

AHORA = datetime.now(timezone.utc)
PASADO = AHORA - timedelta(days=5)
FUTURO = AHORA + timedelta(days=30)


class _ColeccionVacia:
    async def count_documents(self, query):
        return 0

    async def find_one(self, query, projection=None):
        return None


class _Negocios:
    def __init__(self, doc):
        self.doc = dict(doc)
        self.updates: list[dict] = []

    async def find_one(self, query, projection=None):
        if query.get("_id") == self.doc.get("_id"):
            return dict(self.doc)
        return None

    async def find_one_and_update(self, query, update, return_document=None):
        if query.get("_id") != self.doc.get("_id"):
            return None
        self.updates.append(update["$set"])
        self.doc.update(update["$set"])
        return dict(self.doc)


class _Db:
    def __init__(self, doc):
        self.negocios = _Negocios(doc)
        self.productos = _ColeccionVacia()
        self.ventas_cuentas = _ColeccionVacia()
        self.usuarios = _ColeccionVacia()


async def _cambiar_plan(
    doc: dict,
    *,
    plan: str = "monthly",
    payment_status: str | None = "paid",
    paid_until: datetime | None = FUTURO,
):
    db = _Db(doc)
    with (
        patch.object(admin_routes, "get_db", return_value=db),
        patch.object(admin_routes, "registrar_auditoria", new=AsyncMock()),
    ):
        salida = await admin_routes.cambiar_plan(
            str(doc["_id"]),
            admin_routes.AdminPlanUpdate(
                plan=plan,
                payment_status=payment_status,
                paid_until=paid_until,
            ),
            admin={"username": "root"},
        )
    return db, salida


class CambiarPlanReactivacionTest(unittest.IsolatedAsyncioTestCase):
    async def test_pagado_vigente_quita_solo_lectura_y_modo_exploracion(self):
        for estado in ("preview", "expired"):
            with self.subTest(estado=estado):
                oid = ObjectId()
                db, salida = await _cambiar_plan(
                    {
                        "_id": oid,
                        "nombre": "Tienda Sol",
                        "status": "read_only",
                        "plan": "pilot",
                        "payment_status": "pending",
                        "paid_until": PASADO,
                        "subscription_status": estado,
                        "subscription_expires_at": PASADO,
                    }
                )
                self.assertEqual(salida.status, "active")
                self.assertEqual(db.negocios.doc["status"], "active")
                self.assertEqual(
                    db.negocios.doc["subscription_status"], "active"
                )
                self.assertEqual(
                    db.negocios.doc["subscription_expires_at"],
                    FUTURO.astimezone(timezone.utc),
                )
                self.assertEqual(db.negocios.doc["payment_status"], "paid")
                self.assertEqual(db.negocios.doc["plan"], "monthly")
                self.assertEqual(
                    db.negocios.doc["paid_until"], FUTURO.astimezone(timezone.utc)
                )

    async def test_pagado_con_vigencia_pasada_no_reactiva(self):
        oid = ObjectId()
        db, salida = await _cambiar_plan(
            {
                "_id": oid,
                "nombre": "Tienda Sol",
                "status": "read_only",
                "subscription_status": "expired",
                "subscription_expires_at": PASADO,
            },
            paid_until=PASADO,
        )
        self.assertEqual(salida.status, "read_only")
        self.assertEqual(db.negocios.doc["status"], "read_only")
        self.assertEqual(db.negocios.doc["subscription_status"], "expired")
        self.assertEqual(db.negocios.doc["payment_status"], "paid")

    async def test_pendiente_con_vigencia_futura_no_reactiva(self):
        oid = ObjectId()
        db, salida = await _cambiar_plan(
            {
                "_id": oid,
                "nombre": "Tienda Sol",
                "status": "read_only",
                "subscription_status": "preview",
            },
            payment_status="pending",
        )
        self.assertEqual(salida.status, "read_only")
        self.assertEqual(db.negocios.doc["subscription_status"], "preview")

    async def test_lifetime_se_conserva_al_marcar_pagado(self):
        oid = ObjectId()
        db, salida = await _cambiar_plan(
            {
                "_id": oid,
                "nombre": "Tienda Sol",
                "status": "read_only",
                "subscription_status": "lifetime",
                "subscription_expires_at": None,
            }
        )
        self.assertEqual(salida.status, "active")
        self.assertEqual(db.negocios.doc["status"], "active")
        self.assertEqual(db.negocios.doc["subscription_status"], "lifetime")
        self.assertIsNone(db.negocios.doc.get("subscription_expires_at"))

    async def test_suspendida_no_se_reactiva_solo_por_marcar_pagado(self):
        oid = ObjectId()
        db, salida = await _cambiar_plan(
            {
                "_id": oid,
                "nombre": "Tienda Sol",
                "status": "suspended",
                "subscription_status": "preview",
            }
        )
        self.assertEqual(salida.status, "suspended")
        self.assertEqual(db.negocios.doc["status"], "suspended")

    async def test_sin_estado_de_pago_en_payload_usa_el_guardado(self):
        oid = ObjectId()
        db, salida = await _cambiar_plan(
            {
                "_id": oid,
                "nombre": "Tienda Sol",
                "status": "read_only",
                "payment_status": "paid",
                "paid_until": FUTURO,
                "subscription_status": "preview",
            },
            payment_status=None,
            paid_until=None,
        )
        self.assertEqual(salida.status, "active")
        self.assertEqual(db.negocios.doc["status"], "active")
        self.assertEqual(db.negocios.doc["subscription_status"], "active")
        self.assertEqual(
            db.negocios.doc["subscription_expires_at"],
            FUTURO.astimezone(timezone.utc),
        )

    async def test_acepta_pagado_en_espanol(self):
        modelo = admin_routes.AdminPlanUpdate(
            plan="annual", payment_status="Pagado", paid_until=FUTURO
        )
        self.assertEqual(modelo.payment_status, "paid")


class ActivarPlanReactivacionTest(unittest.IsolatedAsyncioTestCase):
    async def test_activar_plan_tambien_quita_solo_lectura(self):
        oid = ObjectId()
        db = _Db(
            {
                "_id": oid,
                "nombre": "Tienda Sol",
                "status": "read_only",
                "subscription_status": "preview",
            }
        )
        with (
            patch.object(admin_routes, "get_db", return_value=db),
            patch.object(admin_routes, "registrar_auditoria", new=AsyncMock()),
            patch.object(
                admin_routes,
                "contar_registros",
                new=AsyncMock(return_value=0),
            ),
        ):
            salida = await admin_routes.activar_plan(
                str(oid),
                admin_routes.AdminPlanAccion(days=30),
                admin={"username": "root"},
            )
        self.assertEqual(salida.subscription_status, "active")
        self.assertEqual(db.negocios.doc["status"], "active")
        self.assertEqual(db.negocios.doc["subscription_status"], "active")
        self.assertGreater(
            db.negocios.doc["subscription_expires_at"],
            datetime.now(timezone.utc),
        )


if __name__ == "__main__":
    unittest.main()

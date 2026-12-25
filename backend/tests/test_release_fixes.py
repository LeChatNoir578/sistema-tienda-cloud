"""Pruebas de regresión: validación legible, voz tolerante y anaqueles."""

from __future__ import annotations

import json
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bson import ObjectId
from fastapi import HTTPException
from fastapi.exceptions import RequestValidationError
from pydantic import ValidationError

from backend import main as main_module
from backend.dependencies import (
    _modo_previsto,
    _modo_sesion,
    _store_id_sesion,
    require_modo,
)
from backend.models import (
    AssistantCommand,
    EmpleadoCreate,
    EmpleadoUpdate,
    ShelfCreate,
    SupplierNoteVoiceRequest,
    VoiceAgentConfirmRequest,
    VoiceAgentRequest,
    VoiceParseProduct,
)
from backend.routes import backup, categorias, ferreteria, voz
from backend.security import create_access_token, decode_access_token


class FakeRequest:
    def __init__(
        self,
        method: str = "POST",
        path: str = "/api/v1/voice/agent",
        headers: dict[str, str] | None = None,
    ):
        self.method = method
        self.url = SimpleNamespace(path=path)
        self.headers = headers or {}
        self.state = SimpleNamespace()


class FakeCursor:
    def __init__(self, docs):
        self.docs = list(docs)

    async def to_list(self, length=None):
        return list(self.docs)


class FakeShelves:
    def __init__(self, docs=None):
        self.docs = list(docs or [])
        self.inserted: list[dict] = []

    def find(self, query, projection=None):
        return FakeCursor(self.docs)

    async def insert_one(self, doc):
        nuevo = dict(doc)
        nuevo["_id"] = ObjectId()
        self.inserted.append(nuevo)
        self.docs.append(nuevo)
        return SimpleNamespace(inserted_id=nuevo["_id"])


class FakeDB:
    def __init__(self, shelves=None, tienda=None):
        self.hardware_shelves = FakeShelves(shelves)
        self.tienda = tienda

    @property
    def negocios(self):
        tienda = self.tienda

        class Negocios:
            async def find_one(self, query, projection=None):
                return tienda

        return Negocios()


class VozModelosTest(unittest.TestCase):
    def test_campos_opcionales_nulos_no_fallan(self):
        payload = VoiceAgentRequest(
            text="  hola  ",
            history=None,
            context=None,
            lang=None,
        )
        self.assertEqual(payload.text, "hola")
        self.assertEqual(payload.history, [])
        self.assertEqual(payload.context, {})
        self.assertEqual(payload.lang, "es")

    def test_history_y_contexto_con_tipos_raros_se_normalizan(self):
        payload = VoiceAgentRequest(
            text="lista",
            history="no es lista",
            context=["tampoco"],
            lang="fr",
        )
        self.assertEqual(payload.history, [])
        self.assertEqual(payload.context, {})
        self.assertEqual(payload.lang, "es")

    def test_texto_vacio_o_espacios_se_rechaza(self):
        for modelo in (
            VoiceAgentRequest,
            VoiceParseProduct,
            SupplierNoteVoiceRequest,
            AssistantCommand,
        ):
            with self.subTest(modelo=modelo.__name__):
                with self.assertRaises(ValidationError):
                    modelo(text="   ")

    def test_categorias_y_lang_tolerantes(self):
        payload = VoiceParseProduct(
            text="  tornillo  ",
            categories=None,
        )
        self.assertEqual(payload.text, "tornillo")
        self.assertEqual(payload.categories, [])
        nota = SupplierNoteVoiceRequest(text="  arroz  ", lang="EN")
        self.assertEqual(nota.text, "arroz")
        self.assertEqual(nota.lang, "en")

    def test_confirmar_agente_normaliza_acciones(self):
        payload = VoiceAgentConfirmRequest(
            history=None,
            actions={
                "type": None,
                "payload": None,
                "missing_fields": "price",
            },
        )
        self.assertEqual(len(payload.actions), 1)
        self.assertEqual(payload.actions[0].type, "create_product")
        self.assertEqual(payload.actions[0].payload, {})
        self.assertEqual(payload.actions[0].missing_fields, ["price"])
        with self.assertRaises(ValidationError):
            VoiceAgentConfirmRequest(actions=None)

    def test_anaquel_tolera_opcionales_y_limpia_nombre(self):
        shelf = ShelfCreate(
            nombre="  Tornillería   fina ",
            code="",
            description="   ",
            sort_order=None,
        )
        self.assertEqual(shelf.nombre, "Tornillería fina")
        self.assertIsNone(shelf.codigo)
        self.assertIsNone(shelf.descripcion)
        self.assertIsNone(shelf.orden)
        with self.assertRaises(ValidationError):
            ShelfCreate(nombre="   ")


class EmpleadosPasswordTest(unittest.TestCase):
    def test_password_empleado_minimo_ocho_caracteres(self):
        for debil in ("1234", "1234567", "        ", ""):
            with self.subTest(password=debil):
                with self.assertRaises(ValidationError):
                    EmpleadoCreate(
                        name="Ana", username="ana_caja", password=debil
                    )
                with self.assertRaises(ValidationError):
                    EmpleadoUpdate(password=debil)
        valido = EmpleadoCreate(
            name="Ana", username="ana_caja", password="ClaveSegura1"
        )
        self.assertEqual(valido.password, "ClaveSegura1")
        cambio = EmpleadoUpdate(password="OtraClave8")
        self.assertEqual(cambio.password, "OtraClave8")
        self.assertIsNone(EmpleadoUpdate(password=None).password)


class JwtModoTest(unittest.TestCase):
    def test_business_mode_queda_firmado_en_el_jwt(self):
        token = create_access_token(
            user_id="user-1",
            username="dueno",
            rol="owner",
            tienda="Ferretería",
            tienda_id=str(ObjectId()),
            role="owner",
            business_mode="hardware",
        )
        claims = decode_access_token(token)
        self.assertEqual(claims["business_mode"], "hardware")

    def test_business_mode_invalido_no_se_firma(self):
        token = create_access_token(
            user_id="user-1",
            username="dueno",
            rol="owner",
            tienda="Ferretería",
            tienda_id=str(ObjectId()),
            business_mode="otro",
        )
        self.assertNotIn("business_mode", decode_access_token(token))

    def test_store_id_firmado_tiene_prioridad(self):
        token_store = ObjectId()
        user_store = ObjectId()
        request = FakeRequest()
        request.state.jwt_claims = {"store_id": str(token_store)}
        usuario = {"tienda_id": str(user_store)}
        self.assertEqual(
            _store_id_sesion(request, usuario), str(token_store)
        )
        request.state.jwt_claims = {"store_id": "$tienda_id"}
        self.assertEqual(_store_id_sesion(request, usuario), str(user_store))


class ModoDependenciaTest(unittest.IsolatedAsyncioTestCase):
    async def test_solo_superadmin_puede_previsualizar(self):
        request = FakeRequest(headers={"x-malife-preview-mode": "hardware"})
        request.state.usuario_actual = {"role": "owner"}
        self.assertIsNone(_modo_previsto(request))

        request.state.usuario_actual = {"role": "superadmin"}
        self.assertEqual(_modo_previsto(request), "hardware")

        request.headers["x-malife-preview-mode"] = "inventado"
        self.assertIsNone(_modo_previsto(request))

    async def test_modo_preview_no_toca_la_bd(self):
        request = FakeRequest(headers={"x-malife-preview-mode": "hardware"})
        request.state.usuario_actual = {"role": "superadmin"}
        request.state.jwt_claims = {"business_mode": "retail"}
        with patch("backend.dependencies.get_db") as get_db:
            modo = await _modo_sesion(request, str(ObjectId()))
        self.assertEqual(modo, "hardware")
        get_db.assert_not_called()

    async def test_modo_usa_bd_y_luego_claim_como_respaldo(self):
        oid = ObjectId()
        request = FakeRequest()
        request.state.usuario_actual = {"role": "owner"}
        request.state.jwt_claims = {"business_mode": "retail"}
        db = FakeDB(tienda={"_id": oid, "business_mode": "hardware"})
        with patch("backend.dependencies.get_db", return_value=db):
            self.assertEqual(await _modo_sesion(request, str(oid)), "hardware")
        request.state.jwt_claims = {"business_mode": "food"}
        with patch("backend.dependencies.get_db", return_value=FakeDB()):
            self.assertEqual(await _modo_sesion(request, str(oid)), "food")

    async def test_require_modo_acepta_preview_superadmin(self):
        oid = ObjectId()
        request = FakeRequest(headers={"x-malife-preview-mode": "hardware"})
        request.state.usuario_actual = {"role": "superadmin"}
        request.state.jwt_claims = {
            "store_id": str(oid),
            "business_mode": "retail",
        }
        db = FakeDB(tienda={"_id": oid, "business_mode": "retail"})
        with patch("backend.dependencies.get_db", return_value=db):
            usuario = await require_modo("hardware")(
                request, {"role": "superadmin"}
            )
        self.assertEqual(usuario["role"], "superadmin")

    async def test_require_modo_prioriza_bd_y_rechaza_otro_giro(self):
        oid = ObjectId()
        request = FakeRequest()
        request.state.usuario_actual = {"role": "owner"}
        request.state.jwt_claims = {
            "store_id": str(oid),
            "business_mode": "hardware",
        }
        db = FakeDB(tienda={"_id": oid, "business_mode": "retail"})
        with patch("backend.dependencies.get_db", return_value=db):
            with self.assertRaises(HTTPException) as ctx:
                await require_modo("hardware")(request, {"role": "owner"})
        self.assertEqual(ctx.exception.status_code, 403)


class ValidacionHandlerTest(unittest.IsolatedAsyncioTestCase):
    async def test_error_validacion_es_400_con_campo_y_log(self):
        exc = RequestValidationError(
            [
                {
                    "loc": ("body", "actions", 0, "type"),
                    "msg": "Field required",
                    "type": "missing",
                }
            ]
        )
        request = FakeRequest(path="/api/v1/voice/agent/confirm")
        with self.assertLogs("sistema_tienda", level="WARNING") as logs:
            response = await main_module._validacion_error(request, exc)
        self.assertEqual(response.status_code, 400)
        body = json.loads(response.body)
        self.assertEqual(body["field"], "actions[0].type")
        self.assertEqual(body["fields"], ["actions[0].type"])
        self.assertEqual(body["errors"][0]["type"], "missing")
        self.assertIn("actions[0].type", body["detail"])
        self.assertIn("actions[0].type", "\n".join(logs.output))


class FerreteriaAnaquelTest(unittest.IsolatedAsyncioTestCase):
    async def test_crear_anaquel_persiste_store_y_modo_del_jwt(self):
        store_oid = ObjectId()
        ajeno = ObjectId()
        db = FakeDB()
        payload = ShelfCreate(
            nombre="  Plomería  ",
            code="",
            description="  ",
            sort_order=None,
            store_id=str(ajeno),
            business_mode="retail",
        )
        request = FakeRequest()
        request.state.jwt_claims = {
            "store_id": str(store_oid),
            "tienda_id": str(ajeno),
            "business_mode": "retail",
        }
        request.state.usuario_actual = {"role": "owner"}
        with patch.object(ferreteria, "get_db", return_value=db):
            salida = await ferreteria.crear_anaquel(
                payload=payload,
                request=request,
                tienda_id=str(ajeno),
                modo="hardware",
            )
        self.assertEqual(salida.nombre, "Plomería")
        self.assertEqual(len(db.hardware_shelves.inserted), 1)
        doc = db.hardware_shelves.inserted[0]
        self.assertEqual(doc["store_id"], str(store_oid))
        self.assertEqual(doc["tienda_id"], str(store_oid))
        self.assertEqual(doc["business_mode"], "hardware")
        self.assertEqual(doc["name"], "Plomería")
        self.assertIsNone(doc["code"])
        self.assertIsNone(doc["description"])
        self.assertEqual(doc["sort_order"], 0)

    async def test_crear_anaquel_duplicado_responde_409(self):
        store_oid = ObjectId()
        existente = {
            "_id": ObjectId(),
            "store_id": str(store_oid),
            "tienda_id": str(store_oid),
            "business_mode": "hardware",
            "name": "Plomería",
            "nombre": "Plomería",
        }
        db = FakeDB(shelves=[existente])
        request = FakeRequest()
        request.state.jwt_claims = {"store_id": str(store_oid)}
        request.state.usuario_actual = {"role": "owner"}
        with patch.object(ferreteria, "get_db", return_value=db):
            with self.assertRaises(HTTPException) as ctx:
                await ferreteria.crear_anaquel(
                    payload=ShelfCreate(nombre="plomería"),
                    request=request,
                    tienda_id=str(store_oid),
                    modo="hardware",
                )
        self.assertEqual(ctx.exception.status_code, 409)
        self.assertEqual(db.hardware_shelves.inserted, [])


def _coincide_doc(doc: dict, query: dict) -> bool:
    for clave, esperado in (query or {}).items():
        if clave == "$or":
            if not any(_coincide_doc(doc, sub) for sub in esperado):
                return False
            continue
        if clave == "$and":
            if not all(_coincide_doc(doc, sub) for sub in esperado):
                return False
            continue
        actual = doc.get(clave)
        if isinstance(esperado, dict):
            if "$exists" in esperado:
                if (clave in doc) != bool(esperado["$exists"]):
                    return False
                continue
            if "$ne" in esperado:
                if actual == esperado["$ne"]:
                    return False
                continue
            if "$in" in esperado:
                if actual not in esperado["$in"]:
                    return False
                continue
            if "$type" in esperado:
                if esperado["$type"] == "string" and not isinstance(actual, str):
                    return False
                continue
            if "$regex" in esperado:
                continue
        if actual != esperado:
            return False
    return True


class FakeAgentCollection:
    def __init__(self, docs=None):
        self.docs = list(docs or [])
        self.inserted: list[dict] = []

    def find(self, query, projection=None):
        return FakeCursor(
            [doc for doc in self.docs if _coincide_doc(doc, query)]
        )

    async def insert_one(self, doc):
        nuevo = dict(doc)
        nuevo["_id"] = ObjectId()
        self.inserted.append(nuevo)
        self.docs.append(nuevo)
        return SimpleNamespace(inserted_id=nuevo["_id"])

    async def insert_many(self, docs):
        insertos: list[dict] = []
        for doc in docs:
            nuevo = dict(doc)
            nuevo["_id"] = ObjectId()
            self.inserted.append(nuevo)
            self.docs.append(nuevo)
            insertos.append(nuevo)
        # Return list of SimpleNamespace like insert_one does
        return [SimpleNamespace(inserted_id=d["_id"]) for d in insertos]


class FakeAgentDB:
    def __init__(self):
        self.hardware_shelves = FakeAgentCollection()
        self.productos = FakeAgentCollection()
        self.categories = FakeAgentCollection()
        self.menu_items = FakeAgentCollection()


class VozRutasTest(unittest.IsolatedAsyncioTestCase):
    async def test_agente_recorta_texto_y_no_falla_por_opcionales(self):
        payload = VoiceAgentRequest(
            text="  2 cocas y 1 pan  ",
            history=None,
            context=None,
            lang=None,
        )
        with (
            patch.object(voz.config, "GROQ_API_KEY", "test-key"),
            patch.object(
                voz,
                "_chat_json",
                new=AsyncMock(return_value={"reply": "ok", "actions": []}),
            ) as chat,
        ):
            respuesta = await voz.agente_voz(payload, modo="retail")
        self.assertEqual(respuesta.reply, "ok")
        self.assertEqual(chat.await_args.args[0], "2 cocas y 1 pan")

    async def test_agente_acepta_message_historial_y_calculadora(self):
        payload = VoiceAgentRequest(
            message="  suma 120 + 45 + 30 ",
            history=[
                {"role": "user", "content": "hola"},
                "turno suelto",
            ],
            context=None,
            lang="es",
        )
        self.assertEqual(payload.text, "suma 120 + 45 + 30")
        with (
            patch.object(voz.config, "GROQ_API_KEY", "test-key"),
            patch.object(
                voz,
                "_chat_json",
                new=AsyncMock(
                    return_value={
                        "reply": "",
                        "actions": [
                            {
                                "type": "calculate",
                                "expression": "120 + 45 + 30",
                                "summary": "Calcular",
                                "payload": {},
                            }
                        ],
                    }
                ),
            ) as chat,
        ):
            respuesta = await voz.agente_voz(payload, modo="retail")
        self.assertEqual(len(respuesta.actions), 1)
        accion = respuesta.actions[0]
        self.assertEqual(accion.type, "calculate")
        self.assertEqual(accion.expression, "120 + 45 + 30")
        self.assertEqual(accion.result, 195)
        self.assertEqual(respuesta.reply, "120 + 45 + 30 = 195")
        self.assertEqual(chat.await_args.args[0], "suma 120 + 45 + 30")
        self.assertEqual(
            chat.await_args.kwargs["history"],
            [
                {"role": "user", "content": "hola"},
                {"role": "user", "content": "turno suelto"},
            ],
        )

    def test_evaluar_expresion_aritmetica_es_segura(self):
        self.assertEqual(voz._evaluar_expresion("120 + 45 + 30"), 195)
        self.assertEqual(voz._evaluar_expresion("2 * (3 + 4)"), 14)
        self.assertEqual(voz._evaluar_expresion("10 / 4"), 2.5)
        self.assertEqual(voz._evaluar_expresion("2^3"), 8)
        for mala in (
            "",
            "__import__('os').system('ls')",
            "2 ** 13",
            "10 / 0",
            "abc + 1",
            "1; 2",
        ):
            with self.subTest(expresion=mala):
                with self.assertRaises(ValueError):
                    voz._evaluar_expresion(mala)

    async def test_confirmar_ejecuta_acciones_encadenadas_en_orden(self):
        store_id = str(ObjectId())
        db = FakeAgentDB()
        payload = VoiceAgentConfirmRequest(
            actions=[
                {
                    "type": "create_shelf",
                    "summary": "Crear anaquel: Plomería",
                    "payload": {"name": "Plomería"},
                },
                {
                    "type": "create_product",
                    "summary": "Crear producto: Codo 1/2",
                    "payload": {
                        "name": "Codo 1/2",
                        "quantity": 10,
                        "price": 15,
                        "unit": "pza",
                        "shelf": "Plomería",
                    },
                },
            ]
        )
        with (
            patch.object(voz, "get_db", return_value=db),
            patch.object(
                voz, "registrar_auditoria", new=AsyncMock()
            ) as auditoria,
        ):
            salida = await voz.confirmar_agente_voz(
                payload=payload,
                tienda_id=store_id,
                modo="hardware",
                usuario={"_id": ObjectId(), "role": "owner"},
            )
        self.assertEqual(salida.saved_count, 2)
        self.assertEqual(
            [r["type"] for r in salida.results],
            ["create_shelf", "create_product"],
        )
        self.assertEqual(len(db.hardware_shelves.inserted), 1)
        self.assertEqual(len(db.productos.inserted), 1)
        anaquel = db.hardware_shelves.inserted[0]
        producto = db.productos.inserted[0]
        self.assertEqual(anaquel["tienda_id"], store_id)
        self.assertEqual(anaquel["business_mode"], "hardware")
        self.assertEqual(producto["tienda_id"], store_id)
        self.assertEqual(producto["business_mode"], "hardware")
        self.assertEqual(producto["shelf_id"], str(anaquel["_id"]))
        self.assertEqual(producto["cantidad"], 10)
        self.assertEqual(producto["precio_venta"], 15)
        auditoria.assert_awaited_once()

    def test_prompt_agente_explica_categorias_y_sinonimos(self):
        prompt = voz._sistema_agente(
            "retail",
            "es",
            "CATEGORÍAS EXISTENTES DE ESTA TIENDA: Bebidas, General / Otros",
        )
        for texto in (
            "create_category",
            "sección",
            "departamento",
            "grupo",
            "familia",
            "línea",
            "Crea una categoría llamada Bebidas",
            "Plomería",
            "category",
            "needs_clarification=false",
        ):
            self.assertIn(texto, prompt)
        accion = voz._normalizar_accion_agente(
            {
                "type": "create_category",
                "payload": {"category": "Herramientas"},
            },
            "retail",
            "es",
        )
        self.assertIsNotNone(accion)
        self.assertEqual(accion.type, "create_category")
        self.assertEqual(accion.payload["name"], "Herramientas")
        self.assertEqual(accion.missing_fields, [])
        self.assertIn("Herramientas", accion.summary)

    async def test_agente_crea_categoria_sin_aclaracion_y_contexto_lista(self):
        store_id = str(ObjectId())
        db = FakeAgentDB()
        db.categories = FakeAgentCollection(
            [
                {"_id": ObjectId(), "nombre": "Bebidas", "base": True},
                {
                    "_id": ObjectId(),
                    "nombre": "Privada de otra",
                    "base": False,
                    "tienda_id": str(ObjectId()),
                },
                {
                    "_id": ObjectId(),
                    "nombre": "Herramientas",
                    "base": False,
                    "tienda_id": store_id,
                },
            ]
        )
        respuesta_groq = {
            "reply": "Listo, preparé la categoría Herramientas.",
            "needs_clarification": False,
            "actions": [
                {
                    "type": "create_category",
                    "summary": "Crear categoría: Herramientas",
                    "payload": {"name": "Herramientas"},
                }
            ],
        }
        with (
            patch.object(voz.config, "GROQ_API_KEY", "test-key"),
            patch.object(voz, "get_db", return_value=db),
            patch.object(
                voz,
                "_chat_json",
                new=AsyncMock(return_value=respuesta_groq),
            ) as chat,
        ):
            respuesta = await voz.agente_voz(
                VoiceAgentRequest(
                    text="crea una nueva categoría llamada Herramientas"
                ),
                modo="retail",
                tienda_id=store_id,
            )
        self.assertFalse(respuesta.needs_clarification)
        self.assertEqual(
            [a.type for a in respuesta.actions], ["create_category"]
        )
        self.assertEqual(
            respuesta.actions[0].payload, {"name": "Herramientas"}
        )
        self.assertEqual(respuesta.actions[0].missing_fields, [])
        self.assertIn("Herramientas", respuesta.actions[0].summary)
        sistema = chat.await_args.args[1]
        self.assertIn("Bebidas", sistema)
        self.assertIn("Herramientas", sistema)
        self.assertNotIn("Privada de otra", sistema)

    async def test_confirmar_crea_categoria_por_tienda_y_reutiliza_duplicado(
        self,
    ):
        store_id = str(ObjectId())
        otra = str(ObjectId())
        db = FakeAgentDB()
        db.categories = FakeAgentCollection(
            [
                {
                    "_id": ObjectId(),
                    "nombre": "Bebidas",
                    "nombre_lower": "bebidas",
                    "base": False,
                    "tienda_id": otra,
                    "store_id": otra,
                }
            ]
        )
        payload = VoiceAgentConfirmRequest(
            actions=[
                {
                    "type": "create_category",
                    "payload": {"name": "  Bebidas  "},
                }
            ]
        )
        with (
            patch.object(voz, "get_db", return_value=db),
            patch.object(voz, "registrar_auditoria", new=AsyncMock()),
        ):
            salida = await voz.confirmar_agente_voz(
                payload=payload,
                tienda_id=store_id,
                modo="retail",
                usuario={"_id": ObjectId(), "role": "owner"},
            )
        self.assertEqual(salida.saved_count, 1)
        self.assertEqual(
            [r["type"] for r in salida.results], ["create_category"]
        )
        self.assertFalse(salida.results[0]["reused"])
        self.assertEqual(len(db.categories.inserted), 1)
        doc = db.categories.inserted[0]
        self.assertEqual(doc["nombre"], "Bebidas")
        self.assertEqual(doc["nombre_lower"], "bebidas")
        self.assertFalse(doc["base"])
        self.assertEqual(doc["tienda_id"], store_id)
        self.assertEqual(doc["store_id"], store_id)
        self.assertEqual(doc["business_mode"], "retail")

        duplicado = VoiceAgentConfirmRequest(
            actions=[
                {
                    "type": "create_category",
                    "payload": {"name": "bebidas"},
                }
            ]
        )
        with (
            patch.object(voz, "get_db", return_value=db),
            patch.object(voz, "registrar_auditoria", new=AsyncMock()),
        ):
            salida2 = await voz.confirmar_agente_voz(
                payload=duplicado,
                tienda_id=store_id,
                modo="retail",
                usuario={"_id": ObjectId(), "role": "owner"},
            )
        self.assertEqual(salida2.saved_count, 0)
        self.assertTrue(salida2.results[0]["reused"])
        self.assertIn("ya existe", salida2.results[0]["message"])
        self.assertEqual(salida2.message, salida2.results[0]["message"])
        self.assertEqual(len(db.categories.inserted), 1)

    async def test_confirmar_categoria_hardware_crea_anaquel_y_producto(
        self,
    ):
        store_id = str(ObjectId())
        db = FakeAgentDB()
        payload = VoiceAgentConfirmRequest(
            actions=[
                {
                    "type": "create_category",
                    "summary": "Crear categoría: Plomería",
                    "payload": {"name": "Plomería"},
                },
                {
                    "type": "create_product",
                    "summary": "Crear producto: Codo de media",
                    "payload": {
                        "name": "Codo de media",
                        "quantity": 5,
                        "price": 12,
                        "unit": "pza",
                        "category": "Plomería",
                    },
                },
            ]
        )
        with (
            patch.object(voz, "get_db", return_value=db),
            patch.object(voz, "registrar_auditoria", new=AsyncMock()),
        ):
            salida = await voz.confirmar_agente_voz(
                payload=payload,
                tienda_id=store_id,
                modo="hardware",
                usuario={"_id": ObjectId(), "role": "owner"},
            )
        self.assertEqual(salida.saved_count, 2)
        self.assertEqual(
            [r["type"] for r in salida.results],
            ["create_category", "create_product"],
        )
        self.assertEqual(len(db.categories.inserted), 1)
        self.assertEqual(db.categories.inserted[0]["business_mode"], "hardware")
        self.assertEqual(len(db.hardware_shelves.inserted), 1)
        anaquel = db.hardware_shelves.inserted[0]
        producto = db.productos.inserted[0]
        self.assertEqual(anaquel["tienda_id"], store_id)
        self.assertEqual(anaquel["store_id"], store_id)
        self.assertEqual(anaquel["business_mode"], "hardware")
        self.assertEqual(anaquel["name"], "Plomería")
        self.assertEqual(producto["categoria"], "Plomería")
        self.assertEqual(producto["shelf_id"], str(anaquel["_id"]))

    def test_categorias_personalizadas_se_filtran_por_tienda(self):
        esperado = {
            "$or": [
                {"base": True},
                {"tienda_id": "tienda-a"},
                {
                    "base": {"$ne": True},
                    "tienda_id": {"$exists": False},
                },
            ]
        }
        self.assertEqual(categorias.filtro_categorias("tienda-a"), esperado)
        self.assertEqual(backup._filtro("categories", "tienda-a"), esperado)
        self.assertEqual(
            backup._filtro("products", "tienda-a"), {"tienda_id": "tienda-a"}
        )

    async def test_eliminar_categoria_ajena_responde_404(self):
        oid = ObjectId()

        class CategoriasFalsas:
            deleted = False

            async def find_one(self, query):
                if (
                    query.get("tienda_id") == "tienda-b"
                    and query["_id"] == oid
                    and query.get("base") == {"$ne": True}
                ):
                    return {
                        "_id": oid,
                        "nombre": "Privada",
                        "base": False,
                        "tienda_id": "tienda-b",
                    }
                return None

            async def delete_one(self, query):
                self.deleted = True
                return SimpleNamespace(deleted_count=1)

        cats = CategoriasFalsas()
        with patch.object(
            categorias,
            "get_db",
            return_value=SimpleNamespace(categories=cats),
        ):
            with self.assertRaises(HTTPException) as ctx:
                await categorias.eliminar_categoria(
                    str(oid), tienda_id="tienda-a"
                )
        self.assertEqual(ctx.exception.status_code, 404)
        self.assertFalse(cats.deleted)

    def test_mime_audio_usa_extension_o_tipo_valido(self):
        self.assertEqual(
            voz._mime_audio("dictado.m4a", "application/octet-stream"),
            "audio/mp4",
        )
        self.assertEqual(
            voz._mime_audio("dictado.webm", "application/octet-stream"),
            "audio/webm",
        )
        self.assertEqual(
            voz._mime_audio("dictado", "audio/x-m4a"), "audio/mp4"
        )
        self.assertEqual(
            voz._mime_audio("dictado", "application/octet-stream"),
            "audio/webm",
        )


if __name__ == "__main__":
    unittest.main()

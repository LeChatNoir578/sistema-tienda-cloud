"""Configuración central de la API.

Todas las variables se leen del entorno (Render) o del archivo ``.env``
ubicado junto a este módulo para desarrollo local. Nunca se hardcodean
credenciales de producción.
"""

from __future__ import annotations

import os
from pathlib import Path

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")


def _int_env(name: str, default: int) -> int:
    try:
        return int(os.getenv(name, str(default)))
    except (TypeError, ValueError):
        return default


MONGODB_URI: str = os.getenv("MONGODB_URI", "").strip()
MONGODB_DB: str = (
    os.getenv("DB_NAME") or os.getenv("MONGODB_DB") or "sistema_tienda"
).strip()

SECRET_KEY: str = os.getenv(
    "SECRET_KEY", "dev-secret-key-cambiar-en-produccion"
).strip()
JWT_ALGORITHM: str = "HS256"
TOKEN_EXPIRE_MINUTES: int = _int_env("TOKEN_EXPIRE_MINUTES", 720)

TIENDA_NOMBRE: str = os.getenv("TIENDA_NOMBRE", "Mi Tienda").strip() or "Mi Tienda"
ADMIN_USERNAME: str = (
    os.getenv("ADMIN_USERNAME", "admin").strip().lower() or "admin"
)
ADMIN_PASSWORD: str = os.getenv("ADMIN_PASSWORD", "admin123")

# Cuenta separada de super administrador (no se expone en el registro público).
SUPERADMIN_EMAIL: str = os.getenv("SUPERADMIN_EMAIL", "").strip().lower()
SUPERADMIN_PASSWORD: str = os.getenv("SUPERADMIN_PASSWORD", "")

# Dictado de voz con Groq Whisper (opcional: sin clave el frontend avisa).
GROQ_API_KEY: str = os.getenv("GROQ_API_KEY", "").strip()
GROQ_MODELO: str = os.getenv(
    "GROQ_WHISPER_MODEL", "whisper-large-v3-turbo"
).strip()
GROQ_CHAT_MODEL: str = os.getenv(
    "GROQ_CHAT_MODEL", "llama-3.1-8b-instant"
).strip()

# La API se consume desde Flutter Web y apps móviles, por lo que se permite
# cualquier origen. La autenticación viaja en el header Authorization (JWT),
# no en cookies, así que allow_credentials debe permanecer en False.
CORS_ORIGINS: list[str] = ["*"]

IS_DEFAULT_SECRET: bool = SECRET_KEY == "dev-secret-key-cambiar-en-produccion"

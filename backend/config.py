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

# JWT_SECRET es el nombre recomendado; SECRET_KEY se conserva por
# compatibilidad con despliegues existentes.
SECRET_KEY: str = (
    os.getenv("JWT_SECRET") or os.getenv("SECRET_KEY") or
    "dev-secret-key-cambiar-en-produccion"
).strip()
JWT_ALGORITHM: str = "HS256"
TOKEN_EXPIRE_MINUTES: int = _int_env("TOKEN_EXPIRE_MINUTES", 720)

TIENDA_NOMBRE: str = os.getenv("TIENDA_NOMBRE", "Mi Tienda").strip() or "Mi Tienda"
ADMIN_USERNAME: str = (
    os.getenv("ADMIN_USERNAME", "admin").strip().lower() or "admin"
)
# Sin valor por defecto: si no está configurada no se siembra el usuario
# inicial (evita credenciales conocidas en instalaciones nuevas).
ADMIN_PASSWORD: str = os.getenv("ADMIN_PASSWORD", "").strip()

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
# Modelo multimodal para leer fotos de notas de proveedor.
GROQ_VISION_MODEL: str = os.getenv(
    "GROQ_VISION_MODEL", "meta-llama/llama-4-scout-17b-16e-instruct"
).strip()

# Gemini (Google AI Studio) como IA principal; sin clave el backend usa Groq.
GEMINI_API_KEY: str = os.getenv("GEMINI_API_KEY", "").strip()
GEMINI_MODEL: str = os.getenv("GEMINI_MODEL", "gemini-2.0-flash").strip()

def _origenes_cors() -> list[str]:
    """ALLOWED_ORIGINS separado por comas; nunca ``*`` por defecto."""
    crudo = os.getenv("ALLOWED_ORIGINS", "").strip()
    if not crudo:
        return ["https://sistema-tienda-web-q4v7.onrender.com"]
    return [origen.strip().rstrip("/") for origen in crudo.split(",") if origen.strip()]


# La autenticación viaja en el header Authorization (JWT), no en cookies:
# allow_credentials permanece en False.
CORS_ORIGINS: list[str] = _origenes_cors()
# Desarrollo local (Flutter usa un puerto variable).
CORS_ORIGIN_REGEX: str = os.getenv(
    "ALLOWED_ORIGIN_REGEX",
    r"http://localhost(:\d+)?|http://127\.0\.0\.1(:\d+)?",
).strip()

# Límites ligeros en memoria (por minuto).
RATE_LIMIT_AUTH: int = _int_env("RATE_LIMIT_AUTH", 8)
RATE_LIMIT_AI: int = _int_env("RATE_LIMIT_AI", 20)

IS_DEFAULT_SECRET: bool = SECRET_KEY == "dev-secret-key-cambiar-en-produccion"

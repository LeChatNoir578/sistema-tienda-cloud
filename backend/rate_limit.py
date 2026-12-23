"""Limitador de peticiones en memoria (ventana fija, sin Redis).

Suficiente para una sola instancia gratuita en Render y para proteger la
cuota de Groq de abusos automatizados. No persiste entre reinicios.
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from threading import Lock
from typing import Optional


@dataclass
class _Ventana:
    inicio: float
    total: int


class RateLimiter:
    """Cuenta intentos por clave dentro de una ventana de tiempo."""

    def __init__(self, limite: int, ventana_segundos: float = 60.0):
        self.limite = max(1, int(limite))
        self.ventana = float(ventana_segundos)
        self._datos: dict[str, _Ventana] = {}
        self._lock = Lock()
        self._ultima_limpieza = 0.0

    def hit(
        self, clave: str, *, ahora: Optional[float] = None
    ) -> tuple[bool, int]:
        """Registra un intento y devuelve (permitido, segundos a esperar)."""
        momento = time.monotonic() if ahora is None else float(ahora)
        with self._lock:
            self._limpiar(momento)
            actual = self._datos.get(clave)
            if actual is None or momento - actual.inicio >= self.ventana:
                self._datos[clave] = _Ventana(momento, 1)
                return True, 0
            if actual.total >= self.limite:
                restante = self.ventana - (momento - actual.inicio)
                return False, max(1, int(restante) + 1)
            actual.total += 1
            return True, 0

    def reset(self) -> None:
        """Vacía los contadores (pruebas o reinicio de ventana)."""
        with self._lock:
            self._datos.clear()
            self._ultima_limpieza = 0.0

    def _limpiar(self, momento: float) -> None:
        if momento - self._ultima_limpieza < self.ventana:
            return
        self._ultima_limpieza = momento
        vencidas = [
            clave
            for clave, ventana in self._datos.items()
            if momento - ventana.inicio >= self.ventana
        ]
        for clave in vencidas:
            self._datos.pop(clave, None)

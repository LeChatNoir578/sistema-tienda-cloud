#!/usr/bin/env bash
# Build del frontend Flutter Web para Render (sitio estático).
#
# Render no trae Flutter preinstalado, así que se descarga el SDK la primera
# vez que corre el build. La URL de la API se inyecta con --dart-define.
set -euo pipefail

FLUTTER_VERSION="${FLUTTER_VERSION:-3.44.2}"
FLUTTER_DIR="${HOME}/flutter-sdk"
API_BASE_URL="${API_BASE_URL:-http://localhost:8000}"

if [ ! -x "${FLUTTER_DIR}/bin/flutter" ]; then
  echo "Descargando Flutter ${FLUTTER_VERSION}..."
  rm -rf "${FLUTTER_DIR}"
  git clone --depth 1 --branch "${FLUTTER_VERSION}" \
    https://github.com/flutter/flutter.git "${FLUTTER_DIR}"
fi

export PATH="${FLUTTER_DIR}/bin:${PATH}"

flutter config --no-analytics >/dev/null 2>&1 || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/../frontend_flutter"

flutter --version
flutter pub get
flutter build web --release --dart-define="API_BASE_URL=${API_BASE_URL}"

echo "Build web listo en $(pwd)/build/web (API: ${API_BASE_URL})"

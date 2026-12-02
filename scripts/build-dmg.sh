#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UV_BIN="${UV_BIN:-uv}"
exec "$UV_BIN" run --no-project --python "${TALK_ZERO_BUILD_PYTHON:-3.12}" \
  --with 'dmgbuild==1.6.7' --with 'ds-store==1.3.3' --with 'mac-alias==2.2.3' \
  python "$PROJECT_ROOT/scripts/build-dmg.py" "${1:-$PROJECT_ROOT/dist/Talk Zero.app}"

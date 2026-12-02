#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
python3 - <<'PY'
import json
cfg=json.load(open('scripts/release.json'))
assert cfg['published'] is True, 'Create the repository and set published=true for a distributable updater build. See docs/RELEASING.md.'
PY
./scripts/test.sh
./scripts/build-app.sh
./scripts/build-dmg.sh
./scripts/generate-appcast.sh
printf '\nReady locally. Upload the DMG to GitHub Releases BEFORE publishing appcast.xml.\n'

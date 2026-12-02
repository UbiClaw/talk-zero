#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ICON_BUILD_ROOT="${TALK_ZERO_BUILD_DIR:-$HOME/Library/Caches/Talk-Zero/build}"
mkdir -p "$ICON_BUILD_ROOT"
xcrun swiftc -parse-as-library "$PROJECT_ROOT/macos/Sources/TalkZero/BrandArtwork.swift" "$PROJECT_ROOT/scripts/build-icon.swift" -o "$ICON_BUILD_ROOT/build-icon"
"$ICON_BUILD_ROOT/build-icon" "$PROJECT_ROOT" "${TALK_ZERO_ICON_OUTPUT_ROOT:-$PROJECT_ROOT}"

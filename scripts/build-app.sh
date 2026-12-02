#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_ROOT/shared/updates/link-macos-sdk.sh"
cd "$PROJECT_ROOT"
# The updater key is separate from Apple code signing. Keep it outside Git.
if [[ ! -f macos/Resources/UpdatePublicKey.txt ]]; then
  swift scripts/setup-update-key.swift "$PROJECT_ROOT"
fi
./scripts/build-icon.sh
SWIFT_BUILD_ROOT="${TALK_ZERO_SWIFT_SCRATCH_PATH:-$PROJECT_ROOT/macos/.build}"
swift build --package-path macos --scratch-path "$SWIFT_BUILD_ROOT" -c release -Xlinker -rpath -Xlinker @executable_path/../Frameworks "${macos_sdk_link_flags[@]}"
BUILD_BIN="$(swift build --package-path macos --scratch-path "$SWIFT_BUILD_ROOT" -c release --show-bin-path)"
BUILD_ROOT="${TALK_ZERO_BUILD_DIR:-$HOME/Library/Caches/Talk-Zero/build}"
mkdir -p "$BUILD_ROOT"
APP_DIR="$BUILD_ROOT/Talk Zero.app"
# Assemble and sign outside cloud-synced folders, which can add Finder metadata.
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/Tools" "$APP_DIR/Contents/Frameworks"
cp "$BUILD_BIN/TalkZero" "$APP_DIR/Contents/MacOS/TalkZero"
cp scripts/patch-layout.zsh scripts/atomic-replace.zsh scripts/administrator-replace.applescript scripts/PatchCatalog.plist "$APP_DIR/Contents/Resources/Tools/"
SPARKLE="$(find "$SWIFT_BUILD_ROOT/artifacts" -path '*/macos-arm64_x86_64/Sparkle.framework' -type d -print -quit)"
[[ -n "$SPARKLE" ]] || { echo 'Sparkle framework missing' >&2; exit 1; }
ditto "$SPARKLE" "$APP_DIR/Contents/Frameworks/Sparkle.framework"
cp "$SWIFT_BUILD_ROOT/checkouts/Sparkle/LICENSE" "$APP_DIR/Contents/Resources/Sparkle-LICENSE"
cp "$PROJECT_ROOT/LICENSE" "$APP_DIR/Contents/Resources/LICENSE"
cp "$PROJECT_ROOT/docs/THIRD_PARTY_NOTICES.md" "$APP_DIR/Contents/Resources/THIRD_PARTY_NOTICES.md"
ICON_SOURCE="${TALK_ZERO_ICON_OUTPUT_ROOT:-$PROJECT_ROOT}/macos/Resources/AppIcon.icns"
if [[ -f "$ICON_SOURCE" ]]; then cp "$ICON_SOURCE" "$APP_DIR/Contents/Resources/"; fi
python3 - "$PROJECT_ROOT" "$APP_DIR" <<'PY'
import json,plistlib,re,sys
from pathlib import Path
root,app=map(Path,sys.argv[1:])
cfg=json.loads((root/'scripts/release.json').read_text())
assert re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+',cfg['repository'])
info={
 'CFBundleIdentifier':'io.github.hoonably.talk-zero',
 'CFBundleName':'Talk Zero','CFBundleDisplayName':'Talk Zero · 톡제로',
 'CFBundleExecutable':'TalkZero','CFBundlePackageType':'APPL',
 'CFBundleShortVersionString':cfg['version'],'CFBundleVersion':str(cfg['build']),
 'LSUIElement':True,
 'CFBundleIconFile':'AppIcon','LSMinimumSystemVersion':'13.0','NSHighResolutionCapable':True,
 'NSAppleEventsUsageDescription':'광고를 제거하거나 복원할 때 카카오톡을 정상 종료합니다.',
 'NSAppBundlesUsageDescription':'카카오톡의 화면 배치 파일을 교체하여 하단 광고 영역을 정리하거나 원래 화면으로 복구합니다.',
 'AKRepository':cfg['repository'],'AKPublished':cfg['published'],
 'AKDownloadURL':cfg['public_site_url'],'AKSupportURL':cfg.get('support_url',cfg['public_site_url']),
 'SUFeedURL':cfg['feed_url'],
 'SUPublicEDKey':(root/'macos/Resources/UpdatePublicKey.txt').read_text().strip(),
 'SUEnableAutomaticChecks':True,'SUAutomaticallyUpdate':False,'SUAllowsAutomaticUpdates':False,
 'SUEnableSystemProfiling':False,
 'SUVerifyUpdateBeforeExtraction':True,'SURequireSignedFeed':True,
 'SUSignedFeedFailureExpirationInterval':0,
}
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
PY
# Remove Finder decoration metadata from generated bundles, not quarantine.
xattr -r -d com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
xattr -r -d com.apple.ResourceFork "$APP_DIR" 2>/dev/null || true
# Fail closed if the pinned identity is unavailable, including for local builds.
uv run python -B scripts/sign-mac-app.py "$APP_DIR" --production
if [[ "${TALK_ZERO_LINK_DIST:-1}" == 1 ]]; then
  mkdir -p "$PROJECT_ROOT/dist"
  rm -rf "$PROJECT_ROOT/dist/Talk Zero.app"
  ln -s "$APP_DIR" "$PROJECT_ROOT/dist/Talk Zero.app"
fi
printf 'Built: %s\n' "$APP_DIR"

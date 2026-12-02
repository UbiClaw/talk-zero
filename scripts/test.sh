#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
python3 -m unittest discover -s tests -v
/bin/zsh -n scripts/patch-layout.zsh
/bin/zsh -n scripts/atomic-replace.zsh
TEST_STAGE="$(mktemp -d)"
trap 'rm -rf "$TEST_STAGE"' EXIT
/usr/bin/osacompile -o "$TEST_STAGE/administrator-replace.scpt" scripts/administrator-replace.applescript
xcrun swiftc macos/Sources/TalkZero/PatchState.swift macos/Sources/TalkZero/AppManagementPermission.swift tests/StateChecks.swift -o "$TEST_STAGE/state-checks"
"$TEST_STAGE/state-checks"
xcrun swiftc macos/Sources/TalkZero/PatchState.swift macos/Sources/TalkZero/LayoutFileWriter.swift tests/WriteChecks.swift -o "$TEST_STAGE/write-checks"
"$TEST_STAGE/write-checks"
xcrun swiftc macos/Sources/TalkZero/LaunchBehavior.swift tests/LaunchChecks.swift -o "$TEST_STAGE/launch-checks"
"$TEST_STAGE/launch-checks"
xcrun swiftc macos/Sources/TalkZero/PublicReleaseLinks.swift tests/PublicReleaseLinksChecks.swift -o "$TEST_STAGE/public-release-links-checks"
"$TEST_STAGE/public-release-links-checks"

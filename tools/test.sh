#!/usr/bin/env bash
# tools/test.sh [device-name] — run the unit tests in the iOS 27 simulator.
# Defaults to "iPhone 17 Pro". Defaults the toolchain to the Xcode 27 beta.
set -euo pipefail
cd "$(dirname "$0")/.."

SCHEME=PocketLLM
PROJ=app/PocketLLM.xcodeproj
DEVICE=${1:-iPhone 17 Pro}

XCODE="${POCKETLLM_XCODE:-/Applications/Xcode-beta.app}"
if [ -z "${DEVELOPER_DIR:-}" ]; then
  case "${XCODE%/}" in
    *.app) export DEVELOPER_DIR="${XCODE%/}/Contents/Developer" ;;
    *)     export DEVELOPER_DIR="${XCODE%/}" ;;
  esac
fi
echo "→ toolchain: $(xcrun xcodebuild -version 2>/dev/null | head -1)"

xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcodebuild test -project "$PROJ" -scheme "$SCHEME" \
  -destination "platform=iOS Simulator,name=${DEVICE},OS=27.0" \
  -parallel-testing-enabled NO -derivedDataPath build

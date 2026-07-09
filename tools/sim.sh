#!/usr/bin/env bash
# tools/sim.sh [device-name] [Debug|Release] — build, install, and launch
# PocketLLM in the iOS 27 simulator. Defaults: "iPhone 17 Pro", Debug.
#
# Like flash.sh, defaults the toolchain to the Xcode 27 beta (override with
# POCKETLLM_XCODE or DEVELOPER_DIR). The on-device model may report unavailable
# in the simulator depending on your Mac — the app degrades gracefully.
set -euo pipefail
cd "$(dirname "$0")/.."

SCHEME=PocketLLM
PROJ=app/PocketLLM.xcodeproj
DEVICE=${1:-iPhone 17 Pro}
CONFIG=${2:-Debug}

XCODE="${POCKETLLM_XCODE:-/Applications/Xcode-beta.app}"
if [ -z "${DEVELOPER_DIR:-}" ]; then
  case "${XCODE%/}" in
    *.app) export DEVELOPER_DIR="${XCODE%/}/Contents/Developer" ;;
    *)     export DEVELOPER_DIR="${XCODE%/}" ;;
  esac
fi
echo "→ toolchain: $(xcrun xcodebuild -version 2>/dev/null | head -1) ($DEVELOPER_DIR)"

xcrun simctl boot "$DEVICE" 2>/dev/null || true   # ignore "already booted"
open -a Simulator

xcodebuild -project "$PROJ" -scheme "$SCHEME" -configuration "$CONFIG" \
  -sdk iphonesimulator27.0 -destination "platform=iOS Simulator,name=${DEVICE},OS=27.0" \
  -derivedDataPath build build

APP="build/Build/Products/${CONFIG}-iphonesimulator/${SCHEME}.app"
xcrun simctl install booted "$APP"
BUNDLE_ID=$(defaults read "$(pwd)/$APP/Info" CFBundleIdentifier)
xcrun simctl launch booted "$BUNDLE_ID"
echo "▶  ${SCHEME} (${CONFIG}) running in the ${DEVICE} simulator"

#!/usr/bin/env bash
# tools/flash.sh [Debug|Release] — build, install, and launch PocketLLM on the
# connected iPhone. Modeled on the reference repo's flash recipe.
#
# PocketLLM targets iOS 27 (the Foundation Models reasoning API only exists in
# the iOS 27 SDK), so it MUST build with the Xcode 27 beta. This script defaults
# the toolchain to /Applications/Xcode-beta.app; override with
# POCKETLLM_XCODE=<path-to-Xcode.app> or by exporting DEVELOPER_DIR yourself.
#
# One-time prerequisites:
#   1. Xcode signed into your Apple ID (automatic signing uses the team in the
#      project; change DEVELOPMENT_TEAM in the project if it isn't yours).
#   2. iPhone: Settings → Privacy & Security → Developer Mode → on (reboots).
#   3. Plug in via USB and "Trust This Computer".
#   4. Real on-device generation needs Apple Intelligence enabled (A17 Pro /
#      M-series). Without it the app still runs but shows an "unavailable" banner.
#
# If device auto-detection misfires, run `xcrun devicectl list devices`, copy the
# UDID, and `export POCKETLLM_DEVICE=<udid>`.
set -euo pipefail
cd "$(dirname "$0")/.."   # repo root, so it works from anywhere

# Parameterized so other app targets (ReasoningLab) reuse the same, proven
# build/detect/install/launch path; defaults keep `just flash` unchanged.
SCHEME=${FLASH_SCHEME:-PocketLLM}
PROJ=${FLASH_PROJ:-app/PocketLLM.xcodeproj}
DERIVED=${FLASH_DERIVED:-build}
CONFIG=${1:-Release}

# Toolchain: default to the Xcode 27 beta unless the caller already set one.
XCODE="${POCKETLLM_XCODE:-/Applications/Xcode-beta.app}"
if [ -z "${DEVELOPER_DIR:-}" ]; then
  case "${XCODE%/}" in
    *.app) export DEVELOPER_DIR="${XCODE%/}/Contents/Developer" ;;
    *)     export DEVELOPER_DIR="${XCODE%/}" ;;
  esac
fi
echo "→ toolchain: $(xcrun xcodebuild -version 2>/dev/null | head -1) ($DEVELOPER_DIR)"

DEVICE=${POCKETLLM_DEVICE:-$(xcrun devicectl list devices 2>/dev/null \
  | awk '/iPhone/ && /connected/ {print; exit}' \
  | grep -oiE '[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}')}
[ -n "${DEVICE:-}" ] || { echo "No iPhone found. Plug in via USB, trust this Mac, or export POCKETLLM_DEVICE=<udid>."; exit 1; }

xcodebuild -project "$PROJ" -scheme "$SCHEME" -configuration "$CONFIG" \
  -destination "generic/platform=iOS" -allowProvisioningUpdates \
  -derivedDataPath "$DERIVED" build

APP="${DERIVED}/Build/Products/${CONFIG}-iphoneos/${SCHEME}.app"
xcrun devicectl device install app --device "$DEVICE" "$APP"
BUNDLE_ID=$(defaults read "$(pwd)/$APP/Info" CFBundleIdentifier)
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE_ID"
echo "✈  ${SCHEME} (${CONFIG}) running on ${DEVICE}"

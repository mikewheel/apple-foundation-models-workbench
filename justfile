# PocketLLM — on-device Foundation Models chat + MCP tools.
#
# iOS 27 requires the Xcode 27 beta toolchain (the Foundation Models reasoning
# API only ships in the iOS 27 SDK). Every recipe defaults DEVELOPER_DIR to
# /Applications/Xcode-beta.app; override with `POCKETLLM_XCODE=<path>` or by
# exporting DEVELOPER_DIR yourself.

# List the available recipes.
_default:
    @just --list

# Build + install + launch on a connected iPhone (Release by default).
# Needs Developer Mode + a trusted USB connection; real on-device generation
# needs Apple Intelligence (A17 Pro / M-series). If device auto-detect misfires,
# set POCKETLLM_DEVICE=<udid> (`xcrun devicectl list devices`).
flash CONFIG="Release":
    tools/flash.sh {{CONFIG}}

# Build + install + launch in the iOS 27 simulator (Debug by default).
sim DEVICE="iPhone 17 Pro" CONFIG="Debug":
    tools/sim.sh "{{DEVICE}}" {{CONFIG}}

# Run the unit tests in the iOS 27 simulator.
test DEVICE="iPhone 17 Pro":
    tools/test.sh "{{DEVICE}}"

# --- ReasoningLab (the reasoning demo app; ReasoningKit UI) ---

# Build + install + launch ReasoningLab in the iOS 27 simulator.
lab-sim DEVICE="iPhone 17 Pro" CONFIG="Debug":
    #!/usr/bin/env bash
    set -euo pipefail
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
    xcrun simctl boot "{{DEVICE}}" 2>/dev/null || true
    open -a Simulator
    xcodebuild build -project ReasoningLab/ReasoningLab.xcodeproj -scheme ReasoningLab \
      -configuration {{CONFIG}} -destination "platform=iOS Simulator,name={{DEVICE}},OS=27.0" \
      -derivedDataPath ReasoningLab/build -quiet
    APP=ReasoningLab/build/Build/Products/{{CONFIG}}-iphonesimulator/ReasoningLab.app
    xcrun simctl install "{{DEVICE}}" "$APP"
    xcrun simctl launch "{{DEVICE}}" dev.mbw.ReasoningLab

# Build + install + launch ReasoningLab on a connected iPhone (Release).
lab-flash CONFIG="Release":
    #!/usr/bin/env bash
    set -euo pipefail
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
    DEVICE_ID="${POCKETLLM_DEVICE:-$(xcrun devicectl list devices --hide-headers 2>/dev/null | awk '/connected/ {print $NF; exit}')}"
    if [ -z "$DEVICE_ID" ]; then echo "No connected device found (plug in + trust, or set POCKETLLM_DEVICE=<udid>)." >&2; exit 1; fi
    xcodebuild build -project ReasoningLab/ReasoningLab.xcodeproj -scheme ReasoningLab \
      -configuration {{CONFIG}} -destination "id=$DEVICE_ID" \
      -derivedDataPath ReasoningLab/build -allowProvisioningUpdates -quiet
    APP=ReasoningLab/build/Build/Products/{{CONFIG}}-iphoneos/ReasoningLab.app
    xcrun devicectl device install app --device "$DEVICE_ID" "$APP"
    xcrun devicectl device process launch --device "$DEVICE_ID" dev.mbw.ReasoningLab

# --- ReasoningKit (book-adaptation package; see REASONING_MODEL_TDD_PLAN.md) ---
# These run on the Mac with the default toolchain (Xcode 26+); device runs go
# through Xcode with the plans in ReasoningKit/TestPlans/.

# UnitOnly plan: pure-Swift tests only; everything else skips cleanly.
kit-test:
    REASONINGKIT_TESTPLAN=UnitOnly swift test --package-path ReasoningKit

# DeviceFull plan: everything except .heavy; .device/.parity skip when
# artifacts/fixtures/FM runtime are absent (skip messages name the fix).
kit-test-full:
    swift test --package-path ReasoningKit

# DeviceFull + .heavy (overnight-class: dev25 sweeps, baselines, milestones).
kit-test-heavy:
    REASONINGKIT_RUN_HEAVY=1 swift test --package-path ReasoningKit

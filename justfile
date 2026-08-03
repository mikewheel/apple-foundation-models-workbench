# Apple Foundation Models Workbench — recipes for PocketLLM, ReasoningLab,
# ReasoningKit, and the docs site.
#
# iOS 27 requires the Xcode 27 beta toolchain (the Foundation Models reasoning
# API only ships in the iOS 27 SDK). Every recipe defaults DEVELOPER_DIR to
# /Applications/Xcode-beta.app; override with `POCKETLLM_XCODE=<path>` (the
# env names predate the repo outgrowing PocketLLM) or by exporting
# DEVELOPER_DIR yourself.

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

# Drive ReasoningLab's UI in the simulator against a scripted stand-in model.
# The simulator can't run Foundation Models (calls fail instantly), so this is
# the way to exercise the live run screen without a device. DEBUG builds only.
lab-demo DEVICE="iPhone 17 Pro":
    #!/usr/bin/env bash
    set -euo pipefail
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
    xcrun simctl boot "{{DEVICE}}" 2>/dev/null || true
    open -a Simulator
    xcodebuild build -project ReasoningLab/ReasoningLab.xcodeproj -scheme ReasoningLab \
      -configuration Debug -destination "platform=iOS Simulator,name={{DEVICE}},OS=27.0" \
      -derivedDataPath ReasoningLab/build -quiet
    xcrun simctl install "{{DEVICE}}" ReasoningLab/build/Build/Products/Debug-iphonesimulator/ReasoningLab.app
    SIMCTL_CHILD_REASONINGLAB_AUTOSTART=demo xcrun simctl launch "{{DEVICE}}" dev.mbw.ReasoningLab

# Build + install + launch ReasoningLab on a connected iPhone (Release).
# Delegates to tools/flash.sh (same detection/signing path as `just flash`);
# set POCKETLLM_DEVICE=<udid> if auto-detection misfires.
lab-flash CONFIG="Release":
    FLASH_SCHEME=ReasoningLab FLASH_PROJ=ReasoningLab/ReasoningLab.xcodeproj FLASH_DERIVED=ReasoningLab/build tools/flash.sh {{CONFIG}}

# --- ReasoningKit (the book-adaptation Swift package) ---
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

# --- Docs (Sphinx site in docs/; published to GitHub Pages by .github/workflows/docs.yml) ---
# One-time setup: python3 -m venv .venv && .venv/bin/pip install -r docs/requirements.txt

# Build the docs site into docs/_build/html (warnings are errors, as in CI).
docs:
    #!/usr/bin/env bash
    set -euo pipefail
    SPHINX=sphinx-build
    [ -x .venv/bin/sphinx-build ] && SPHINX=.venv/bin/sphinx-build
    "$SPHINX" -W --keep-going -b html docs docs/_build/html
    echo "→ open docs/_build/html/index.html"

# Build, then serve at http://localhost:8000 (search needs http, not file://).
docs-serve: docs
    python3 -m http.server 8000 --directory docs/_build/html

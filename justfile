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

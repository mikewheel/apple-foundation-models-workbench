#!/usr/bin/env bash
# tools/export_model.sh <base|reasoning> [output-dir]
#
# Exports Qwen3-0.6B for iOS via Apple's Core AI export tooling
# (github.com/apple/coreai-models). Run on the Mac; artifacts are never
# committed (plan §2). Copy the produced bundle to the device / test host and
# name it after the BackendID (see ModelStore.exportHint):
#   coreAI_qwen3_0_6b_base.aimodel / coreAI_qwen3_0_6b_reasoning.aimodel
# For test hosts, drop it in $REASONINGKIT_MODEL_DIR or
# ~/Library/Application Support/ReasoningKit/Models/.
set -euo pipefail

VARIANT="${1:?usage: export_model.sh <base|reasoning> [output-dir]}"
OUT="${2:-./exports}"

# Where the coreai-models checkout lives (clone it next to this repo by default).
COREAI_REPO="${COREAI_REPO:-../coreai-models}"
if [ ! -d "$COREAI_REPO" ]; then
  echo "coreai-models checkout not found at $COREAI_REPO." >&2
  echo "  git clone https://github.com/apple/coreai-models \"$COREAI_REPO\"" >&2
  exit 1
fi

case "$VARIANT" in
  base)
    # The book's base model (ch. 1–7 baseline): Qwen/Qwen3-0.6B-Base.
    # TODO(R2): confirm whether the registry preset expects "Qwen/Qwen3-0.6B"
    # (post-trained) or "Qwen/Qwen3-0.6B-Base"; the book uses the *base*
    # checkpoint for ch. 2–6 and the reasoning variant for comparison.
    MODEL="Qwen/Qwen3-0.6B-Base"
    ;;
  reasoning)
    # The official post-trained ("reasoning") variant + its tokenizer with
    # native <think> tokens (book ch. 7/8).
    MODEL="Qwen/Qwen3-0.6B"
    ;;
  *)
    echo "unknown variant: $VARIANT (want base|reasoning)" >&2
    exit 1
    ;;
esac

# iOS exports fix the context length at export time — the plan chooses 4096
# (MATH prompts are short; the book caps generation at 2048 new tokens).
# TODO(R2): confirm the exact context-length flag name via
#   (cd "$COREAI_REPO" && uv run coreai.llm.export --help)
# and add it here; the qwen3 README shows --platform/--compression/--output-dir.
echo "→ exporting $MODEL (iOS) into $OUT"
(
  cd "$COREAI_REPO"
  uv run coreai.llm.export "$MODEL" --platform iOS --output-dir "$OUT"
)

echo "→ done. Inspect the bundle in Xcode (function signatures, tensor shapes,"
echo "  context length, quantization) — this replaces the book's appendix C"
echo "  source-reading. Then copy/rename per ModelStore.exportHint."

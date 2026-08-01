# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "reasoning-from-scratch",
#   "torch",
#   "transformers",
#   "safetensors",
# ]
# ///
"""Export a book-trained checkpoint (ch. 6 RLVR / ch. 8 SFT) to a Core AI
iOS bundle: book `Qwen3Model` state_dict → HF `Qwen3ForCausalLM` →
`save_pretrained` → `coreai.llm.export <local path> --platform iOS`.

Usage:  uv run tools/export_checkpoint.py <checkpoint.pt> <rlvr|distilled> [--out DIR]

The exported bundle then follows ModelStore naming:
  coreAI_qwen3_0_6b_rlvr.aimodel / coreAI_qwen3_0_6b_distilled.aimodel
Keep the SAME iOS export settings as the base export (context length 4096)
so A/B comparisons are artifact-apples to artifact-apples (plan ch. 6c).
"""

from __future__ import annotations

import argparse
import pathlib
import subprocess
import sys


def load_book_state_dict(checkpoint: pathlib.Path):
    # TODO(book): torch.load the book's Qwen3Model state_dict (ch. 6 saves
    # periodic + interrupt-safe checkpoints; ch. 8 saves the SFT student).
    raise NotImplementedError("TODO: load the book checkpoint")


def map_to_hf(state_dict):
    # TODO(book/R2): key-map the book's Qwen3Model parameter names onto
    # transformers Qwen3ForCausalLM (28 blocks, GQA, RMSNorm, 1024-dim
    # embeddings, 151936-token head — book appendix C). The book repo may ship
    # a converter already — check before writing one.
    raise NotImplementedError("TODO: state_dict key mapping → Qwen3ForCausalLM")


def export_with_coreai(hf_dir: pathlib.Path, out_dir: pathlib.Path, variant: str):
    # TODO(R2): confirm coreai.llm.export accepts a local HF path (the
    # registry resolves per-model presets; qwen3 preset + local weights).
    # For `distilled`, export with the REASONING-variant tokenizer (think tags
    # are single tokens — ch. 7 amendment: tokenizer changes happen at export
    # time, never in Swift).
    cmd = [
        "uv", "run", "coreai.llm.export", str(hf_dir),
        "--platform", "iOS",
        "--output-dir", str(out_dir),
    ]
    print("→", " ".join(cmd))
    raise NotImplementedError("TODO: run inside the coreai-models checkout")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=pathlib.Path)
    parser.add_argument("variant", choices=["rlvr", "distilled"])
    parser.add_argument("--out", type=pathlib.Path, default=pathlib.Path("./exports"))
    args = parser.parse_args()

    state = load_book_state_dict(args.checkpoint)
    hf_dir = map_to_hf(state)
    export_with_coreai(hf_dir, args.out, args.variant)
    return 0


if __name__ == "__main__":
    sys.exit(main())

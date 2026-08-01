# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "reasoning-from-scratch",   # the book's own package — the reference implementation (R5)
#   "torch",
#   "datasets",                 # MATH-500 download (HuggingFaceH4/MATH-500)
# ]
# ///
"""Record the JSON goldens ReasoningKit's `.parity` tests pin against.

Run on the Mac:  uv run tools/record_fixtures.py [--only NAME]

Writes into ReasoningKit/Tests/ReasoningKitTests/Fixtures/ (schemas must stay
in sync with Tests/.../Support/Fixtures.swift). The reference implementations
are, in order of authority (plan §3):
  1. the book's pip package `reasoning-from-scratch` (tokenizer, verifier,
     chat template, split),
  2. the *exported* Core AI artifact driven on the Mac (greedy/logprob/val-loss
     goldens — NEVER the PyTorch bf16 model; plan §6.1).

Every recorder below is a skeleton with TODO markers where the book package /
Core AI CLI supplies the behavior (plan §8). Verify import paths against the
installed package before first run — do not trust the guesses.
"""

from __future__ import annotations

import argparse
import json
import pathlib
import sys

FIXTURES = pathlib.Path(__file__).resolve().parent.parent / (
    "ReasoningKit/Tests/ReasoningKitTests/Fixtures"
)

# ~30 strings per plan §3: ASCII, LaTeX math, unicode superscripts, emoji,
# invented words, non-Latin scripts (exercise 2.1 coverage).
TOKENIZER_CASES = [
    "Hello, world!",
    "What is 2+2?",
    r"\boxed{\dfrac{14}{3}}",
    r"$x^2 + y^2 = z^2$",
    "x² + 45° and 1,234 items",
    "Explain large language models.",
    "supercalifragilisticexpialidocious flooberdoodle",
    "日本語のテキストです。",
    "Ω ≈ 3.14159, √2 ≈ 1.41421",
    "emoji test 🙂🚀🔥",
    # TODO: grow to ~30 cases; every tricky verifier format gets a tokenizer
    # case too when relevant (exercise 3.1 pairing).
]


def record_tokenizer_cases() -> None:
    # TODO(book): from reasoning_from_scratch.<ch02 module> import Qwen3Tokenizer
    # Load BOTH tokenizer variants (base + reasoning), then for each case:
    #   {"text": s, "variant": "base"|"reasoning", "ids": tokenizer.encode(s)}
    # Also copy the raw tokenizer.json files next to the cases as
    # `tokenizer.json` (base) and `tokenizer_reasoning.json` (reasoning) —
    # Ch02/Ch08 tests construct QwenTokenizer from them.
    raise NotImplementedError("TODO: wire to reasoning_from_scratch Qwen3Tokenizer")


def record_verifier_corpus() -> None:
    # TODO(book): from reasoning_from_scratch.<ch03 module> import grade_answer
    # ~200 triples: real Qwen3-0.6B outputs on MATH-500 problems + synthetic
    # edge cases (equivalent fractions, decimals vs fractions, degree signs,
    # thousands separators, tuples, >2000-char garbage).
    # Rows: {"model_answer": ..., "ground_truth": ..., "verdict": grade_answer(...)}
    raise NotImplementedError("TODO: wire to reasoning_from_scratch grade_answer")


def record_greedy_golden() -> None:
    # TODO(coreai): run the EXPORTED .aimodel on the Mac via the Core AI CLI /
    # swift package (NOT PyTorch) for the fixture prompt; record the first 32
    # greedy token IDs: {"prompt": ..., "token_ids": [...]}.
    raise NotImplementedError("TODO: drive the exported artifact via Core AI on the Mac")


def record_logprob_golden() -> None:
    # TODO(coreai): teacher-forced (prompt, answer) pass on the exported
    # artifact; record {"prompt", "answer", "mean_logprob", "sum_logprob"}.
    raise NotImplementedError("TODO: teacher-forced scoring on the exported artifact")


def record_sft_render_fixture() -> None:
    # TODO(book): render ONE chapter-8 training example through the reasoning
    # tokenizer's chat template exactly as the book does (im_start/im_end,
    # generation prompt, EOS-terminated target):
    # {"question", "thinking", "content", "token_ids", "prompt_len"}.
    raise NotImplementedError("TODO: book ch. 8 chat-template rendering")


def record_split_indices() -> None:
    # TODO(book): reproduce the book's split on the 6,695 filtered examples:
    # random.Random(123) shuffle, first 25 = validation (DIVERGENCE D-002 —
    # we record indices; Swift never re-implements Python's RNG).
    # {"validation": [...25 indices...], "train": [...]}
    raise NotImplementedError("TODO: book ch. 8 seeded split")


def record_think_tag_tokens() -> None:
    # TODO(book): reasoning-variant tokenizer; assert <think>/</think> are
    # single tokens: {"open_text": "<think>", "close_text": "</think>",
    # "open_id": 151667, "close_id": 151668}.
    raise NotImplementedError("TODO: reasoning tokenizer think-tag IDs")


def record_training_metrics_sample() -> None:
    # TODO(book): a short (~10-row) GRPO metrics CSV in the book's schema
    # (step,loss,reward_avg,avg_resp_len + ch. 7 extended columns), taken from
    # a real short Mac run of the book's ch. 6/7 training loop.
    raise NotImplementedError("TODO: short GRPO metrics CSV from the book's loop")


def record_val_loss_golden() -> None:
    # TODO(coreai): base-model mean answer-only CE over 3 recorded validation
    # examples, computed on the EXPORTED artifact on the Mac:
    # {"examples": [{"tokenIDs": [...], "promptLength": n}, ...], "meanCE": x}
    raise NotImplementedError("TODO: val-loss golden on the exported artifact")


def record_datasets() -> None:
    # TODO(datasets): download MATH-500 (HuggingFaceH4/MATH-500, MIT) →
    # math500_test.json (500 rows: problem/answer/solution/level/subject/
    # unique_id); then dev25.json — 25 problems stratified 5 per level 1–5,
    # FIXED unique_ids, committed as ReasoningKit *source* resources
    # (Sources/ReasoningKit/Resources) so MathDataset.math500()/dev25() load
    # them on device. Record the chosen dev25 unique_ids here for review.
    raise NotImplementedError("TODO: bundle math500_test.json + stratified dev25.json")


RECORDERS = {
    "tokenizer_cases": record_tokenizer_cases,
    "verifier_corpus": record_verifier_corpus,
    "greedy_golden": record_greedy_golden,
    "logprob_golden": record_logprob_golden,
    "sft_render_fixture": record_sft_render_fixture,
    "split_indices": record_split_indices,
    "think_tag_tokens": record_think_tag_tokens,
    "training_metrics_sample": record_training_metrics_sample,
    "val_loss_golden": record_val_loss_golden,
    "datasets": record_datasets,
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", choices=sorted(RECORDERS), help="record a single fixture")
    args = parser.parse_args()

    FIXTURES.mkdir(parents=True, exist_ok=True)
    targets = {args.only: RECORDERS[args.only]} if args.only else RECORDERS

    failures = []
    for name, recorder in targets.items():
        try:
            recorder()
            print(f"✓ {name}")
        except NotImplementedError as todo:
            failures.append(name)
            print(f"✗ {name}: {todo}")
    if failures:
        print(f"\n{len(failures)} recorder(s) still TODO — see plan §3.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "reasoning-from-scratch",   # the book's own package — the reference implementation (R5)
#   "datasets",                 # MATH-500 download (HuggingFaceH4/MATH-500)
# ]
# ///
"""Record the fixtures and datasets ReasoningKit's tests need.

Run on the Mac:  uv run tools/record_fixtures.py [--only NAME]

Only two recorders remain in this scope, and neither needs a model — which is
the point. Everything the on-device model produces is measured live; the
book-parity we still want is over *text*, and text-in/verdict-out is exactly
what the book's grader is:

  verifier_corpus.json  — ~200 (model_answer, ground_truth, verdict) triples
    graded by the book's own `grade_answer`. This is the one place we can still
    prove agreement with the book: our Swift grader must return an identical
    verdict on every case. Mix real model outputs on MATH-500 problems with
    synthetic edge cases (equivalent fractions, decimals vs fractions, degree
    signs, thousands separators, tuples, >2000-char garbage).

  datasets              — math500_test.json (the 500-problem MATH-500 test set)
    and dev25.json (25 problems stratified 5 per level 1–5, fixed unique_ids).
    Bundled as ReasoningKit *source* resources so MathDataset loads them
    on-device; MATH is MIT-licensed, so redistribution is fine.

The recorders are skeletons with TODO markers where the book's package supplies
the reference behavior (plan §8). Verify import paths against the installed
package before the first run — do not trust the guesses.
"""

from __future__ import annotations

import argparse
import pathlib
import sys

REPO = pathlib.Path(__file__).resolve().parent.parent
FIXTURES = REPO / "ReasoningKit/Tests/ReasoningKitTests/Fixtures"
RESOURCES = REPO / "ReasoningKit/Sources/ReasoningKit/Resources"


def record_verifier_corpus() -> None:
    # TODO(book): from reasoning_from_scratch.<ch03 module> import grade_answer
    # Write FIXTURES/verifier_corpus.json as a JSON array of
    #   {"model_answer": ..., "ground_truth": ..., "verdict": grade_answer(...)}
    # Schema must stay in sync with VerifierCorpusEntry in
    # Tests/ReasoningKitTests/Support/Fixtures.swift.
    #
    # Target: 100% agreement with the Swift grader, zero exclusions. Any case
    # that cannot be matched goes in DIVERGENCES.md with a justification.
    raise NotImplementedError("TODO: wire to reasoning_from_scratch grade_answer")


def record_datasets() -> None:
    # TODO(datasets): download MATH-500 (HuggingFaceH4/MATH-500) →
    # RESOURCES/math500_test.json with the book's schema
    # (problem/answer/solution/level/subject/unique_id). Then build
    # RESOURCES/dev25.json: 25 problems, exactly 5 per level 1–5, chosen once
    # and FIXED by unique_id so every accuracy number in the project is
    # comparable across runs. Print the chosen unique_ids for review.
    raise NotImplementedError("TODO: bundle math500_test.json + stratified dev25.json")


RECORDERS = {
    "verifier_corpus": record_verifier_corpus,
    "datasets": record_datasets,
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", choices=sorted(RECORDERS), help="record a single fixture")
    args = parser.parse_args()

    FIXTURES.mkdir(parents=True, exist_ok=True)
    RESOURCES.mkdir(parents=True, exist_ok=True)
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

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
    """Delegates to gen_verifier_corpus.py, which runs the book's actual
    grade_answer (tools/book_verifier.py — the verifier functions extracted
    verbatim from rasbt/reasoning-from-scratch, Apache-2.0) over the case
    battery. Needs sympy: `python3 -m venv .venv && .venv/bin/pip install
    sympy`, then run with that interpreter. Schema stays in sync with
    VerifierCorpusEntry (incl. extract_first)."""
    import subprocess
    out = FIXTURES / "verifier_corpus.json"
    subprocess.run(
        [sys.executable, str(pathlib.Path(__file__).parent / "gen_verifier_corpus.py"), str(out)],
        check=True)


def record_datasets() -> None:
    """Downloads MATH-500 and rebuilds the bundled resources. dev25 selection
    is deterministic (sorted by unique_id within each level, first 5) so the
    subset is stable across regenerations."""
    import json
    import urllib.request
    url = "https://huggingface.co/datasets/HuggingFaceH4/MATH-500/resolve/main/test.jsonl"
    with urllib.request.urlopen(url) as resp:
        rows = [json.loads(line) for line in resp.read().decode().splitlines() if line.strip()]
    assert len(rows) == 500, f"expected 500 problems, got {len(rows)}"
    (RESOURCES / "math500_test.json").write_text(
        json.dumps(rows, ensure_ascii=False, indent=1))
    dev25 = []
    for level in range(1, 6):
        picks = sorted((r for r in rows if r["level"] == level),
                       key=lambda r: r["unique_id"])[:5]
        assert len(picks) == 5, f"level {level}"
        dev25 += picks
    (RESOURCES / "dev25.json").write_text(json.dumps(dev25, ensure_ascii=False, indent=1))
    print("dev25 unique_ids:", [r["unique_id"] for r in dev25])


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

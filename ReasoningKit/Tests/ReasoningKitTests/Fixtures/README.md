# Test fixtures

Recorded on the Mac by `tools/record_fixtures.py`, which runs the case
battery through the book's own `grade_answer` — the verifier functions
extracted verbatim from the book's repository into `tools/book_verifier.py`
(Apache-2.0, © Sebastian Raschka; needs only `re` + sympy). The `.parity`
test that consumes the fixture skips cleanly while it is absent, naming the
recording command.

| File | Records | Reference |
|---|---|---|
| `verifier_corpus.json` | 101 cases of `{model_answer, ground_truth, verdict, extract_first}` | book `grade_answer` (§3.7, Listing 3.10) |

`extract_first` marks the cases that are full model responses: those are
graded through answer extraction first, exactly as the harness does it.

This is the only golden fixture in scope, and the only one that never needed
a model: the grader is text in, verdict out. Parity with the book's *numbers*
is impossible here (different model — the book's tables are bf16
Qwen3-0.6B), but parity with the book's *grading* is not, and it is what
makes every accuracy figure this project produces mean the same thing the
book's figures mean.

The schema struct lives in `../Support/Fixtures.swift` and must stay in sync
with the recorder.

The MATH-500 and dev25 datasets are **not** fixtures — `record_fixtures.py`
writes them to `Sources/ReasoningKit/Resources/` so `MathDataset` can load
them on-device.

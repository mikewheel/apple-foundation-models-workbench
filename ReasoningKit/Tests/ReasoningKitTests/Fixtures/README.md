# Test fixtures

Recorded on the Mac by `tools/record_fixtures.py`, which uses the book's own
pip package (`reasoning-from-scratch`) as the reference implementation. The
`.parity` test that consumes this skips cleanly while the fixture is absent,
naming the recording command.

| File | Records | Reference |
|---|---|---|
| `verifier_corpus.json` | ~200 `(model_answer, ground_truth, verdict)` triples | book `grade_answer` (§3.7, Listing 3.10) |

This is the only golden left in scope, and it is the only one that never
needed a model: the grader is text in, verdict out. Parity with the book's
*numbers* is impossible here (different model, and the book's tables are
bf16 Qwen3-0.6B) — but parity with the book's *grading* is not, and it is what
makes every accuracy figure this project produces mean the same thing the
book's figures mean.

The schema struct lives in `../Support/Fixtures.swift` and must stay in sync
with the recorder.

The MATH-500 and dev25 datasets are **not** fixtures — `record_fixtures.py`
writes them to `Sources/ReasoningKit/Resources/` so `MathDataset` can load
them on-device.

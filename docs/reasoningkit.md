# ReasoningKit — the package

All logic lives here, behind a small honest interface: `TextGenerator` is
text-in/text-out plus the sampling knobs Apple actually exposes, and
`BackendCapabilities` *names* what the API withholds (logits, logprobs, token
access, swappable weights) so techniques that need them fail loudly —
`ScorerFactory` throws rather than silently substituting a weaker scorer. That
boundary is pinned by tests; if Apple ever exposes more, two failing pins will
say so.

## Layout

| Directory | Contents |
|---|---|
| `Verifier/` | Answer extraction, LaTeX normalization, exact-arithmetic equivalence (`MathExpr`), the grader |
| `Scaling/` | Prompt templates, self-consistency voting |
| `Scoring/` | The book's heuristic scorer, the self-refinement loop |
| `Eval/` | Datasets, harness, reports, baselines, and the comparison engine driving ReasoningLab |
| `Metrics/` | Run log |
| `Backends/` | `TextGenerator`, `BackendCapabilities`, and the Foundation Models backend |
| `Resources/` | The bundled MATH-500 test set and the dev25 subset |

## Running the tests

```bash
just kit-test        # UnitOnly plan — pure Swift, runs anywhere
just kit-test-full   # + device tests (skip cleanly without Apple Intelligence)
just kit-test-heavy  # + dev25/MATH-500 evals and the milestone test
```

Seven Swift Testing suites cover the port chapter by chapter
(`Ch01_Foundations` through `Ch05_ScoringRefinement`, plus backend
error-handling and the comparison engine). Heavy dev25/MATH-500 runs are gated
behind `REASONINGKIT_RUN_HEAVY=1`, and one deliberately red milestone test —
*the best enhancement configuration must beat the recorded greedy baseline on
dev25* — stays red until the experiments say otherwise.

```{include} ../ReasoningKit/TestPlans/README.md
:heading-offset: 1
```

## Fixtures and bundled datasets

The one golden fixture is
`Tests/ReasoningKitTests/Fixtures/verifier_corpus.json`: 101
`(model_answer, ground_truth, verdict)` triples graded by the book's own
`grade_answer`, which the Swift grader must match case for case — currently
101/101, zero exclusions. Parity with the book's *numbers* is impossible here
(different model), but parity with the book's *grading* is what makes every
accuracy figure this project produces mean the same thing the book's figures
mean.

The MATH-500 and dev25 datasets are **not** fixtures — they're bundled as
package resources in `Sources/ReasoningKit/Resources/` so `MathDataset` can
load them on-device.

Both the corpus and the datasets are regenerated on the Mac by the
[Python tools](python-tools.md); the corpus schema stays in sync with
`VerifierCorpusEntry` in `Tests/ReasoningKitTests/Support/Fixtures.swift`.

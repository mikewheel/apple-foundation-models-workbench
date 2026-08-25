# ReasoningKit — the package

All of the experiment's logic lives in ReasoningKit, a Swift package with no
external dependencies. The ReasoningLab app is a thin shell over it.
(PocketLLM predates the package and stands alone.)

Its design starts from a boundary: `TextGenerator` is the interface to any
model — text in, text out, plus the few sampling knobs Apple actually
exposes — and `BackendCapabilities` *names* what the API withholds (raw
next-token scores, probability-based scoring, token access, swappable
weights). Techniques that need a missing capability fail loudly:
`ScorerFactory` throws rather than silently substituting a weaker scorer.
Both sides of that boundary are pinned by tests, so if Apple ever exposes
more, two failing tests will say so.

## Layout

| Directory | Contents |
|---|---|
| `Backends/` | The `TextGenerator` protocol, the capability table, and `AppleFMBackend` — including retry-with-backoff for every transient failure and the mapping of Apple's errors (refusals, rate limits, context overflow, timeouts, and a [safety classifier that failed to run](failures.md)) onto the harness's categories |
| `Verifier/` | The grading pipeline: answer extraction, normalization, and `MathExpr`, an exact-arithmetic equivalence checker that stands in for the book's SymPy |
| `Scaling/` | The book's prompt templates (transcribed verbatim and pinned by snapshot tests) and self-consistency voting |
| `Scoring/` | The book's heuristic scorer and the self-refinement loop |
| `Eval/` | Datasets, the eval harness, reports, append-only baselines, and the comparison engine that drives ReasoningLab |
| `Metrics/` | A JSONL run log, and the [failure telemetry](failures.md) — the per-failure record, the log that collects it during a run, and the aggregate breakdown |
| `Resources/` | The bundled MATH-500 test set (500 problems) and the dev25 subset (25) |

Persistence is all under `Application Support/ReasoningKit/` — reports,
baselines, comparison runs, and the run log. Reports, baselines, and the log
are append-only: past runs are the experiment log. (A comparison run updates
its own single record as it checkpoints, and saved runs can be deleted from
the ReasoningLab UI.)

## Running the tests

```bash
just kit-test        # UnitOnly plan — pure Swift, runs anywhere, sub-second
just kit-test-full   # + device tests (skip cleanly without Apple Intelligence)
just kit-test-heavy  # + dev25 eval sweeps and the milestone test (overnight-class)
```

The suite is 72 tests in 9 suites — five chapter suites tracking the book
(foundations, generation, verifier, inference-time scaling, scoring and
refinement), plus suites for backend error handling, the comparison engine,
the math-text preview, and a meta-suite that enforces the gating rules
below. Run `just kit-test` for the live count.

Every test carries a tag that says what it needs:

- **unit** — pure Swift, no model; the majority of the suite.
- **device** — needs Apple Intelligence available and ready.
- **parity** — compares the Swift grader against the recorded corpus of
  verdicts from the book's Python; needs the fixture, not a model.
- **heavy** — sustained inference (dev25 sweeps, baselines); run explicitly,
  plugged in, via `REASONINGKIT_RUN_HEAVY=1`.
- **milestone** — deliberately red until a project milestone lands; never
  deleted to make the suite green.

The one milestone test, `techniqueLadderBeatsGreedyBaselineOnDev25`, is the
project's definition of done: it runs the ladder of techniques
(chain-of-thought, self-consistency k=5, best-of-5, one refinement round)
over dev25 and asserts the best rung *strictly beats* the recorded
out-of-the-box baseline.

```{include} ../ReasoningKit/TestPlans/README.md
:heading-offset: 1
```

## Fixtures and bundled datasets

The one golden fixture is
`Tests/ReasoningKitTests/Fixtures/verifier_corpus.json`: 101 cases of
(model answer, ground truth, verdict), where every verdict was produced by
the book's actual Python grader. The parity test replays all 101 through the
Swift grader and requires verdict-for-verdict agreement — currently 101/101,
zero exclusions. Parity with the book's *numbers* is impossible here (it's a
different model), but parity with the book's *grading* is what makes every
accuracy figure this project produces mean the same thing the book's figures
mean.

The MATH-500 and dev25 datasets are **not** fixtures — they're bundled as
package resources in `Sources/ReasoningKit/Resources/` so `MathDataset` can
load them on-device.

Both the corpus and the datasets are regenerated on the Mac by the
[Python tools](python-tools.md); the corpus schema stays in sync with
`VerifierCorpusEntry` in `Tests/ReasoningKitTests/Support/Fixtures.swift`.

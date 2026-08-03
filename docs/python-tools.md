# Python tools

Everything on-device is Swift; the Mac-side Python in [`tools/`](https://github.com/mikewheel/apple-foundation-models-workbench/tree/main/tools)
exists for exactly one job: **regenerating the artifacts that pin the project
to the book**.

| File | Role |
|---|---|
| `record_fixtures.py` | The entry point — records the verifier corpus and rebuilds the bundled datasets |
| `gen_verifier_corpus.py` | Runs the case battery through the book's grader and writes `verifier_corpus.json` |
| `book_verifier.py` | The book's chapter-3 verifier functions, extracted verbatim from [`rasbt/reasoning-from-scratch`](https://github.com/rasbt/reasoning-from-scratch) (Apache-2.0, © Sebastian Raschka) — only `re` + `sympy` needed, no torch |

(The `.sh` files in the same directory are build/run helpers for the `just`
recipes, not part of the Python tooling.)

## Running

The one dependency is sympy, declared inline (PEP 723), so
[uv](https://docs.astral.sh/uv/) needs no setup at all:

```bash
uv run tools/record_fixtures.py                    # record everything
uv run tools/record_fixtures.py --only datasets    # or: --only verifier_corpus
```

Plain `python3` works too — give it an interpreter that has sympy:

```bash
python3 -m venv .venv && .venv/bin/pip install sympy
.venv/bin/python tools/record_fixtures.py
```

Both recorders write into the checkout the script lives in, so they can be
invoked from any working directory.

What each recorder writes:

`--only verifier_corpus`
: Runs the battery of 101 `(model_answer, ground_truth)` cases through the
  book's own `grade_answer` and writes the verdicts to
  `ReasoningKit/Tests/ReasoningKitTests/Fixtures/verifier_corpus.json`.

`--only datasets`
: Downloads MATH-500 from Hugging Face and rebuilds
  `math500_test.json` and `dev25.json` under
  `ReasoningKit/Sources/ReasoningKit/Resources/`. The dev25 selection is
  deterministic (sorted by `unique_id` within each level, first 5), so the
  subset is stable across regenerations.

:::{warning}
`verifier_corpus.json` is the **golden fixture** behind the project's central
claim — 101/101 agreement with the book's grader, zero exclusions
(`graderMatchesPythonCorpus` in `Ch03_VerifierTests`). Regenerate it only when
you're deliberately extending the case battery, and re-run
`just kit-test-full` afterward — that's the plan that runs the corpus-parity
test (`just kit-test` skips it): a changed verdict is a finding, not noise,
and belongs in the [divergence ledger](divergences.md).
:::

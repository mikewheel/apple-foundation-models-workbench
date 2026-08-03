# The divergence ledger

This project's credibility rests on one promise: **where the book fixes a
constant, a template, or a procedure, we keep it identical — and every place
we can't or won't, we write it down here, with the test that pins the
behavior.** This page is that ledger. Entries are numbered D-000 onward;
"Book:" describes what the reference implementation does, "Here:" what this
project does instead, and the named test at the end of each entry is the one
that fails if the recorded behavior ever drifts.

:::{note}
Entries sometimes cite "plan §…" or rules like "R5". These refer to the
project's retired planning document, preserved in git history
(`git show 69d5b08:REASONING_MODEL_TDD_PLAN.md`) — the same convention used
by comments throughout the code. The fidelity promise above *is* rule R5.
:::

---

## D-000 — Scope: Apple's shipped model only

**Book:** builds everything from scratch on Qwen3-0.6B weights you control —
tokenizer, decoding loop, samplers, logprob scoring, RL training, distillation.

**Here:** the only model is Apple's built-in on-device model, reached through
the Foundation Models framework. That API takes a prompt and returns text, with
sampling knobs (`.greedy` / `.random(top:seed:)` /
`.random(probabilityThreshold:seed:)`, temperature, response-token cap) and
streaming. It exposes no logits, no per-token logprobs, no token IDs, and no
weights, and it cannot be trained.

So the project answers a narrower question than the book's, on purpose: **how
far can inference-time technique alone push a model you cannot open?** What
that keeps and what it costs:

| Book chapter | Status here |
|---|---|
| 2 Text generation, KV cache, speed | Partial — generation, streaming, determinism, truncation are observable; the tokenizer, decode loop, KV cache, and tokens/sec are not |
| 3 Verifier + MATH-500 eval | **Full** — the verifier is model-agnostic pure Swift; the harness only needs text |
| 4 CoT, temperature, top-p, self-consistency | Procedures **full** (CoT, k seeded samples, vote, tiebreaks, early stop); the from-scratch samplers are gone — the mechanism is Apple's |
| 5 Heuristic scoring, best-of-N, self-refinement | **Full** except the model-confidence (logprob) scorer |
| 6 GRPO / RLVR | Out of scope — no weight updates, no logprobs |
| 7 GRPO improvements, `<think>` reward | Out of scope — needs training signals and token IDs |
| 8 Distillation | Out of scope — no training |

The absent capabilities are still named in `BackendCapabilities`
(`.logits`, `.logprobScoring`, `.tokenAccess`, `.swappableWeights`) and pinned
by `registryDeclaresHonestCapabilities`. Requesting one must throw
(`logprobScorerCapabilityGated`) rather than silently degrade. If Apple later
exposes any of them, those two tests are where it shows up.

The removed work is not lost — it is in the branch's history, in the commits
titled "Narrow scope: …", and the original planning document (with the full
two-track design, per-chapter test specs, and the R1–R6 operating rules) is
retrievable with the `git show` command above.

## D-001 — Self-consistency vote key (ch. 4)

**Book:** `self_consistency_vote` pools votes on the raw extracted answer
strings. **Here:** votes pool on `normalize(extract(answer))` so `14/3` and
`\frac{14}{3}` land in one bucket. Deliberate: strictly reduces spurious ties.
Pinned by `voteKeyIsNormalized` (Ch04_InferenceScalingTests).

## D-002 — SymPy replaced by an exact-rational MathExpr grader (ch. 3)

**Book:** `grade_answer` falls back to SymPy symbolic equivalence.
**Here:** a small exact-arithmetic evaluator over the grammar the book's
normalizer actually emits (integers, decimals, rationals, sqrt, integer powers,
pi, tuples), with everything outside the grammar falling back to string
equality — mirroring the book's "parser returns None" behavior, including the
>2000-char guard.

The contract is *agreement with the book's grader on realistic inputs*, pinned
by the recorded `verifier_corpus.json` (target: 100% agreement, zero
exclusions). Any corpus case moved to an exclusion list must be documented here
with justification. Pinned by `graderMatchesPythonCorpus` (Ch03_VerifierTests).

## D-003 — Response length is measured in characters, not tokens

The book reports mean response length in tokens and throughput in tokens/sec.
Neither is observable here, so `EvalRow.responseLength` counts characters and
`GenerationResult.tokenCount` / `tokensPerSecond` stay nil rather than carrying
an estimate dressed up as a measurement (pinned by `statsArePopulated`).
Character-length trends are still comparable *within* this project — just never
against a book table.

## D-004 — Baselines carry a `label`

`BaselineRecord` has a field the book has no analogue for. Runs that differ
only by technique (greedy vs. CoT vs. self-consistency) are otherwise identical
in every recorded field, so without it a CoT baseline would shadow the plain
one for `Baselines.latest`. Pinned by `cotAccuracyRunRecordedAgainstBaseline`.

## D-005 — Deferred: exact multinomial draw-sequence snapshot

Dropped with the from-scratch samplers. Recorded here only so the plan's
Ch04 test-4 spec isn't silently unaccounted for.

## D-006 — Whole-string bare fractions canonicalize in normalization (ch. 3/4)

**Book:** `normalize_text("14/3")` returns `14/3`. **Here:** a final step
canonicalizes a whole-string bare fraction to the `\frac` output form,
`14/3` → `(14)/(3)`, so every fraction spelling collapses to one normalized
key — the ch. 4 vote-key pooling (D-001) requires `14/3` and `\frac{14}{3}`
to land in the same bucket. Verdict-level grading is unaffected (both grader
sides normalize identically; the parts still compare equivalent — reverified
against the corpus, 101/101). Pinned by `normalizeFractionForms` and
`voteKeyIsNormalized`.

## D-007 — Vote key uses boxed-or-raw, not the full extraction fallback (ch. 4)

The plan's literal formula `normalize(extractFinalCandidate(x))` is
unsatisfiable for bare LaTeX like `\frac{14}{3}`: with no box present, the
book's last-number fallback extracts `3`. `MajorityVote.voteKey` therefore
normalizes `lastBoxed(x) ?? x` — its input is an already-extracted candidate.
The runner still computes `extracted = extractFinalCandidate(text)` first, so
the end-to-end pipeline for model answers is exactly D-001's
`normalize(extract(answer))`.

## D-008 — MathExpr's reach vs. sympy, outside the corpus (ch. 3)

The grader agrees with the book's on all 101 recorded cases (zero
exclusions). Beyond the corpus, known places where sympy would accept and
MathExpr parse-fails (→ falls back to string equality, i.e. grades false
unless identical): symbolic division (`2x/x`), division by radical *sums*
(`1/(1+√2)`), `sqrt(x)**2`, multi-letter symbol splitting (`xy` vs `yx`), and
arbitrary-precision integers (we fail closed on Int64 overflow). These can
only make the on-device accuracy read marginally *lower*, never higher, and
none involve forms MATH-500 ground truths use.

---

## Plan corrections (plan vs. book, caught during transcription)

Places where the planning document turned out to disagree with the book
itself — usually caught by *running* the book's code rather than reading it:

- **§3.9 template label:** the plan draft assumed "Problem:"; the book's
  canonical `render_prompt` (Listing 3.13) uses **"Question:"**. The "Problem:"
  wording is the sidebar's MATH-500-standard alternative and lives in
  `PromptVariant.problemLabel` (Exercise 3.4).
- **Exercise 4.4 example:** the plan's inline example ("[83,83,7,…] → only 3 of
  5 generations") is arithmetically inconsistent with its own "exceeds k/2"
  rule; the tests implement the stated rule and cover both script shapes.
- **Ch02 §-numbers:** an early plan draft cited the stats helper as §2.8, KV
  caching as §2.9, and `torch.compile` as §2.10 (the committed plan dropped
  the numbers); in the book these are §2.7 (Listing 2.3), §2.8, and §2.9
  respectively.
- **Grader expectations (verified by execution):** the plan expected
  `("14/3.", "14/3")` and the cross-form pi tuple to grade correct; the book's
  own `grade_answer` rejects both (sympy parses neither `14/3.` nor `\pi`).
  The corpus records the book's real verdicts and the unit tests now pin them.

## Book errata observed

Two apparent mistakes in the printed book, found and verified along the way:

- **Printed p. 256 (importance-weighted KL sidebar):** the code snippet has an
  unbalanced parenthesis. Intended: `kl = κ · mean(exp(new − old) · (new − ref))`.
  (Out of scope now; recorded because it was verified against the PDF.)
- **Printed p. 329 (Exercise 6.2 solution):** the text says "if we change the
  rollout rewards to `[0., 0., 0., 0.]`" while showing the same list twice; the
  intent is clearly `[1., 1., 1., 1.]`.

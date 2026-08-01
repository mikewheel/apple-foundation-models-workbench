# DIVERGENCES

Per plan R5 (book-fidelity rule): where the book fixes a constant, template, or
procedure, we keep it identical; every forced or deliberate divergence is
recorded here with its rationale and the tests that pin it. Comparability with
the book's published numbers is the point.

Format: ID · scope · what diverges · why · where it is pinned.

---

## D-001 — Self-consistency vote key (ch. 4)

**Book:** `self_consistency_vote` pools votes on the raw extracted answer
strings. **Here:** votes pool on `normalize(extract(answer))` so `14/3` and
`\frac{14}{3}` land in one bucket. Deliberate: strictly reduces spurious ties;
plan ch. 4 amendment declares it. Pinned by `voteKeyIsNormalized`
(Ch04_InferenceScalingTests).

## D-002 — Chapter 8 train/val split is loaded, not recomputed (ch. 8, plan §3)

**Book:** shuffles the filtered examples with Python's `random.Random(123)` and
takes the first 25 as validation. **Here:** the resulting indices are recorded
once on the Mac into `split_indices.json` and loaded; we do not re-implement
Python's Mersenne-Twister shuffle in Swift. Pinned by
`splitLoadsRecordedIndices` (Ch08_DistillationTests).

## D-003 — SymPy replaced by an exact-rational MathExpr grader (ch. 3)

**Book:** `grade_answer` falls back to SymPy symbolic equivalence. **Here:** a
small exact-arithmetic evaluator over the grammar the book's normalizer
actually emits (integers, decimals, rationals, sqrt, integer powers, pi,
tuples), with everything outside the grammar falling back to string equality —
mirroring the book's "parser returns None" behavior, including the >2000-char
guard. The contract is *agreement with the book's grader on realistic inputs*,
pinned by the recorded `verifier_corpus.json` (target: 100% agreement, zero
exclusions). Any corpus case moved to an exclusion list must be documented in
this file with justification. Pinned by `graderMatchesPythonCorpus`
(Ch03_VerifierTests).

## D-004 — Quantized on-device artifacts vs. the book's bf16 numbers (global)

iOS Core AI exports are ~4-bit; the book's tables are bf16. Absolute accuracy
on-device will read lower, and token-for-token output equality with the book's
printed generations is not expected. Every parity claim in this project is
device-vs-Mac **on the same exported artifact** (plan §3, §6.1); any comparison
against a book table must say so explicitly.

## D-005 — Per-rollout seeds in the chapter 6 rollout sampler (ch. 6)

**Book:** chapter 6's rollout code seeds torch *globally* once per run
(`torch.manual_seed(...)`); the explicit per-rollout rule `seed + i + 1` is
chapter 4's (`self_consistency_vote`, Listing 4.17). **Here:** `RolloutSampler`
reuses chapter 4's per-rollout rule because our RNG (SplitMix64) is per-draw
seeded rather than global state, and per-rollout seeds keep individual rollouts
re-runnable — the same property the book cites for chapter 4. Pinned by
`rolloutSamplerProducesGroup` (Ch06_GRPOTests).

## D-006 — Deferred: exact multinomial draw-sequence snapshot (ch. 4)

The plan asks `multinomialSamplerIsSeededAndCalibrated` to snapshot an exact
draw-sequence prefix. No implementation exists yet, so no honest golden can be
authored; the test currently asserts same-seed sequence identity + calibration,
with a TODO to freeze a literal prefix snapshot at implementation time.

---

# Book errata observed (not divergences; we implement the intended form)

- **Printed p. 256 (importance-weighted KL sidebar):** the code snippet has an
  unbalanced parenthesis. Intended expression (implemented here):
  `kl = κ · mean(exp(new_logps − old_logps) · (new_logps − ref_logps))`.
- **Printed p. 329 (Exercise 6.2 solution):** the text says "if we change the
  rollout rewards to `[0., 0., 0., 0.]`" while showing the same list twice; the
  intent is clearly `[1., 1., 1., 1.]`.

# Plan corrections (plan vs. book, caught during transcription)

- **§3.9 template label:** the plan draft assumed "Problem:"; the book's
  canonical `render_prompt` (Listing 3.13) uses **"Question:"**. The
  "Problem:" wording is the sidebar's MATH-500-standard alternative and lives
  in `PromptVariant.problemLabel` (Exercise 3.4).
- **Exercise 4.4 example:** the plan's inline example ("[83,83,7,…] → only 3 of
  5 generations") is arithmetically inconsistent with its own "exceeds k/2"
  rule; the tests implement the stated rule and cover both script shapes.

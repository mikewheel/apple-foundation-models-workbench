# Build a Reasoning Model (From Scratch) → iPhone 17 / iOS 27 Adaptation Plan

> ## ⚠️ Scope note (current) — read this first
>
> **The implemented project is Track A only: Apple's built-in on-device model.**
> The open-weights Core AI / Qwen3-0.6B track described below was scaffolded and
> then deliberately removed, to focus the work on a single question: *how far can
> inference-time technique alone push a model you cannot open?*
>
> In scope today: chapter 3's verifier and eval harness (in full), chapter 4's
> CoT and self-consistency, chapter 5's heuristic scoring, best-of-N, and
> self-refinement, plus the observable parts of chapter 2. Out of scope:
> chapters 6–8 (RL training, GRPO, distillation), the from-scratch samplers,
> and the logprob scorer — each needs logits, token IDs, or weight access that
> the Foundation Models API does not expose.
>
> `DIVERGENCES.md` §D-000 has the full capability table and the reasoning. The
> removed code lives in this branch's history under commits titled
> "Narrow scope: …"; **everything below is retained unchanged** as the design of
> record, so the second track can be revived without re-deriving it.
>
> Where this document and the repo disagree, the repo wins — and any rule below
> that references Core AI, artifacts, or training simply does not apply yet.

**Purpose.** This document adapts Sebastian Raschka's *Build a Reasoning Model (From Scratch)* (Manning, 2026 — 8 chapters, 21 exercises, Python/PyTorch, Qwen3-0.6B) into an on-device iOS 27 project. It is written to be handed to Claude Code, which should turn the per-chapter "Failing tests" sections into a compiling, red Swift Testing suite inside the existing demo app repo (currently: single-turn calls to the iOS 27 on-device model). Mike then implements chapter by chapter until each suite goes green.

**The two deployment targets, per the project thesis:**
1. **Apple's built-in on-device model** via the Foundation Models framework (`SystemLanguageModel` / `LanguageModelSession`).
2. **An open-weights Hugging Face model** (Qwen3-0.6B — the *same model the book uses*) exported through Apple's new **Core AI** framework and run on the iPhone 17.

This is a lucky alignment: Apple's own `apple/coreai-models` registry ships an export recipe for `Qwen/Qwen3-0.6B`, so the book's exact model runs natively on-device. Every experiment in the book becomes a two-column comparison: black-box system model vs. open-weights model you fully control.

---

## 0. Operating rules for Claude Code

These override any instinct to improvise.

**R1 — Install Apple's Core AI skills before writing Core AI code.** Apple ships a Claude Code plugin in the `apple/coreai-models` repo:

```
/plugin marketplace add https://github.com/apple/coreai-models
/plugin install coreai-skills@coreai-models
```

Skills included: `working-with-coreai` (export → run workflow), `model-authoring` (KV-cache patterns, op compatibility, precision rules), `model-compression-exploration` (quantization sweeps). Use them.

**R2 — Never invent Core AI or Foundation Models symbol names.** Core AI is weeks old (WWDC26, June 2026). Ground truth, in order: (1) the `apple/coreai-models` repo's `swift/` package source, (2) Apple's Core AI documentation and WWDC26 sessions 324/325/326, (3) the Foundation Models documentation. Where this document sketches an API (e.g. `CoreAILanguageModel`, decoder graph calls), treat the *shape* as the spec and read the real package for exact names before writing production code. The community `john-rocky/coreai-kit` repo (49 verified models, incl. Qwen3-0.6B at ~454 MB) is a useful working reference but not a required dependency.

**R3 — Stub policy: tests must compile and fail, never fail to compile.** For every production type a test references, generate a compiling stub whose methods `throw ReasoningKitError.unimplemented(#function)`. A red suite that runs is the deliverable; a suite that doesn't build is not.

**R4 — Swift Testing, not XCTest.** Use `import Testing`, `@Suite`, `@Test`, `#expect`, `#require`. XCTest is legacy as of this cycle. Define these tags in one file:

- `.unit` — pure Swift, no model, runs anywhere (CI, simulator).
- `.device` — needs the phone (or an Apple Silicon Mac with the same artifacts): loads a model, touches Foundation Models availability, etc.
- `.parity` — compares device output against recorded golden fixtures from the Mac.
- `.heavy` — long-running (multi-sample evals, sweeps). Excluded from default test plans; run explicitly, plugged in.
- `.milestone` — intentionally red until a project milestone lands (e.g. "distilled model beats base"). Never delete these to make CI green; they *are* the roadmap.

Provide two test plans: `UnitOnly` (`.unit` only) and `DeviceFull` (everything except `.heavy`).

**R5 — Book-fidelity rule.** Where the book fixes a constant (group size, seeds, max-token filters, template wording), keep it identical unless an amendment below says otherwise, and record any forced divergence in `DIVERGENCES.md`. The point is comparability with the book's published numbers.

**R6 — The book PDF is in-repo context.** When a test below cites "book §X.Y", transcribe the referenced constant/template/rule directly from the book into a single canonical Swift constant (e.g. `PromptTemplates.mathBoxed` from §3.9's `render_prompt`) rather than paraphrasing it. One source of truth per string that reaches a model.

---

## 1. The one architectural decision: two tracks behind one protocol

Everything in the book divides cleanly by a single question: **does the technique need logits, or only text?**

- The Foundation Models API exposes prompts, `GenerationOptions` (sampling mode: `.greedy` / `.random(top:seed:)` / `.random(probabilityThreshold:seed:)`, temperature 0–2, max tokens), streaming, `@Generable` guided generation, and tool calling. It does **not** expose per-token probabilities, logits, raw token IDs, or weights. It cannot be trained by you.
- The Core AI path gives you the model as an artifact: a `.aimodel`/`.llmasset` bundle (decoder graph + embedding + tokenizer + metadata) exported from Hugging Face weights, driven step-by-step from Swift. Logits are yours; sampling is yours; the KV cache is a stateful graph you own; checkpoints are swappable.

So the repo defines two backends behind one protocol, plus a token-level sub-protocol only Track B implements:

```swift
public enum BackendID: String, Codable, Sendable { case appleFM, coreAI_qwen3_0_6b_base, coreAI_qwen3_0_6b_reasoning /* + later checkpoints */ }

public struct BackendCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public static let sampledDecoding   = Self(rawValue: 1 << 0) // temp / top-k / top-p knobs exist
    public static let seededSampling    = Self(rawValue: 1 << 1)
    public static let logits            = Self(rawValue: 1 << 2) // raw next-token scores
    public static let logprobScoring    = Self(rawValue: 1 << 3) // teacher-forced scoring of (prompt, answer)
    public static let tokenAccess       = Self(rawValue: 1 << 4) // token IDs in/out
    public static let swappableWeights  = Self(rawValue: 1 << 5) // can load alternate checkpoints
}

public protocol TextGenerator: Sendable {
    var id: BackendID { get }
    var capabilities: BackendCapabilities { get }
    func generate(_ req: GenerationRequest) async throws -> GenerationResult
    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
}

/// Track B only. This is where the book's from-scratch work lives.
public protocol TokenLevelModel: TextGenerator {
    var tokenizer: ReasoningTokenizer { get }
    func prefill(_ tokens: [Int]) async throws -> Logits          // returns last-position logits
    func decodeStep(_ token: Int) async throws -> Logits          // uses internal KV state
    func resetState() async
    /// Teacher-forced: per-position logprobs of `answer` tokens given `prompt` tokens.
    func answerTokenLogprobs(prompt: [Int], answer: [Int]) async throws -> [Double]
}
```

`GenerationResult` must always carry `text`, `tokenCount` (Track B: exact; Track A: estimate or `nil`), `wallTime`, `tokensPerSecond?`, and the resolved `SamplingSpec` used — chapter 3 onward, every experiment is also a measurement.

**Capability matrix — which chapters run where:**

| Book chapter | Track A (Foundation Models) | Track B (Core AI / Qwen3-0.6B) |
|---|---|---|
| 2 Text generation, KV cache, speed | generate/stream only (internals hidden) | **Full**: tokenizer, greedy loop, KV-cache state, throughput |
| 3 Verifier + MATH-500 eval | **Full** (verifier is model-agnostic) | **Full** |
| 4 CoT, temperature, top-p, self-consistency | CoT ✓; sampling via `GenerationOptions` knobs (no from-scratch samplers); self-consistency via k seeded calls | **Full from-scratch**: samplers over raw logits |
| 5 Heuristic + logprob scoring, self-refinement | Heuristic scorer ✓; refinement loop ✓; **no logprob scorer** | **Full** incl. logprob scoring |
| 6 GRPO / RLVR | ✗ (no training, no logprobs) — serves as fixed comparison model | Math + rollouts + eval on device; **weight updates happen on the Mac** (see ch. 6 amendments) |
| 7 GRPO improvements, `<think>` format reward | metrics dashboards only | **Full math on device**; training on Mac |
| 8 Distillation | ✗ as student; *cautious* option as teacher (see ch. 8) | Full pipeline; SFT on Mac; distilled checkpoint runs on device |

The interesting essay practically writes itself from this table: chapters 4–5 quantify what you give up (and keep) behind Apple's API; chapters 6–8 are only possible because Core AI lets you bring your own weights.

---

## 2. Repo layout

Grow the existing demo app into this shape (Claude Code: create the package and test scaffolding first; move the existing single-turn demo code into `AppleFMBackend` — it becomes the first green test):

```
ReasoningLab/                          # existing app target (SwiftUI shell, experiment runner UI)
ReasoningKit/                          # new local Swift package — all logic lives here
  Sources/ReasoningKit/
    Backends/    (TextGenerator.swift, AppleFMBackend.swift, CoreAIBackend.swift, CoreAIDecoder.swift, Tokenizer.swift)
    Verifier/    (AnswerExtraction.swift, Normalization.swift, MathExpr.swift, Grader.swift)
    Scaling/     (Samplers.swift, SelfConsistency.swift, PromptTemplates.swift)
    Scoring/     (HeuristicScore.swift, LogprobScore.swift, SelfRefinement.swift)
    RL/          (Rewards.swift, Advantages.swift, GRPOLoss.swift, Rollouts.swift, ClipKL.swift, Entropy.swift)
    Distill/     (TraceFormatting.swift, SFTDataset.swift, CELoss.swift)
    Eval/        (MathDataset.swift, EvalHarness.swift, EvalReport.swift, Baselines.swift)
    Metrics/     (TrainingCSV.swift, RunLogger.swift)
  Tests/ReasoningKitTests/
    Ch01_FoundationsTests.swift … Ch08_DistillationTests.swift
    Fixtures/                          # JSON goldens (see §3)
    Support/ (Tags.swift, Stubs.swift, MockGenerator.swift)
tools/                                 # Mac-side Python, run with uv; pairs with the book's package
  record_fixtures.py                   # writes Tests/Fixtures/*.json from the book's reference impl
  export_model.sh                      # coreai.llm.export wrappers (base, reasoning, checkpoints)
  export_checkpoint.py                 # book state_dict -> HF format -> coreai export (ch. 6/8)
DIVERGENCES.md
```

Model artifacts (`.aimodel`/`.llmasset` bundles) are **not** committed. Ship them onto the device the way `coreai-kit`'s ChatDemo does (download/copy on first run, cache in Application Support) or embed in the debug build for now; add `ModelStore.swift` to resolve paths, and make every `.device` test `#require` the artifact with a clear skip message naming the export command.

## 3. Fixture recording (Mac side, once per model artifact)

`tools/record_fixtures.py` uses the book's own pip package (`pip install reasoning-from-scratch`) as the reference implementation and writes:

- `tokenizer_cases.json` — ~30 strings (ASCII, LaTeX math, unicode superscripts, emoji, invented words, non-English) → exact token IDs from the book's `Qwen3Tokenizer` (base and reasoning variants).
- `verifier_corpus.json` — ~200 `(model_answer, ground_truth, verdict)` triples where `verdict` is the book's `grade_answer` output. Mix: real Qwen3-0.6B outputs on MATH-500 problems + synthetic edge cases (equivalent fractions, decimals vs fractions, degree signs, thousands separators, tuples, >2000-char garbage).
- `greedy_golden_qwen3base.json` — prompt → first 32 greedy token IDs, recorded by running the **exported `.aimodel` on the Mac via the Core AI CLI tools** (not the PyTorch model — see the quantization caveat in §6).
- `logprob_golden.json` — (prompt, answer) → mean and summed answer logprobs from the same exported artifact on Mac.
- `sft_render_fixture.json` — one chapter-8 training example fully rendered through the chat template → token IDs + prompt_len.
- `split_indices.json` — the chapter-8 train/val split as explicit indices recorded from the book's `random.Random(123)` shuffle (we load the split; we do not re-implement Python's RNG — recorded in `DIVERGENCES.md`).
- `training_metrics_sample.csv` — a short GRPO metrics CSV in the book's schema, for the chapter-7 parser tests.

Also record `dev25.json`: a 25-problem MATH-500 subset stratified across levels 1–5 (5 per level, fixed `unique_id`s). All on-device accuracy work runs on `dev25` by default; full MATH-500 runs are `.heavy` overnight jobs.

---

## 4. Per-chapter plans

Format per chapter: what the book does (one paragraph, so Claude Code has context without re-reading the PDF) → what changes on the Apple stack → **failing tests to write now** → exercise mapping → first moves.

---

### Chapter 1 — Understanding reasoning models (book pp. 1–17)

**Book.** Conceptual only: defines "reasoning" as generating intermediate steps before the final answer; reviews pretrain → SFT → preference-tuning; introduces the three improvement families (inference-time scaling, RL with verifiable rewards, distillation); pattern-matching vs. logical reasoning. No code, no exercises.

**Amendment.** On this project, chapter 1 becomes *environment bring-up*: prove both tracks exist, load, and answer, and encode the conceptual split (black-box vs. open-weights) as an executable capability registry. The existing demo app's single-turn FM call gets refactored into `AppleFMBackend` here.

**Failing tests — `Ch01_FoundationsTests` (`@Suite`):**

1. `fmAvailabilityIsSurfaced` `.device` — `AppleFMBackend.status` maps `SystemLanguageModel.default.availability` into our `BackendStatus` enum (available / deviceNotEligible / notEnabled / modelNotReady / other). Fails: backend unimplemented.
2. `fmSingleTurnReturnsNonEmpty` `.device` — greedy `GenerationOptions`, prompt "What is 2+2?", non-empty `text`, `wallTime > 0`. (Port of the existing demo — first test to go green.)
3. `coreAIArtifactResolvesAndLoads` `.device` — `ModelStore.url(for: .coreAI_qwen3_0_6b_base)` exists; `CoreAIBackend(bundle:)` loads without throwing. Fails until the Mac export has been run and the loader written.
4. `coreAIGeneratesOneGreedyToken` `.device` — `prefill(tokenizer.encode("Explain large language models."))` returns logits with `count == vocabSize` from bundle metadata, and `argmax` is a valid token ID. This is the book's §2.6 "one forward pass, take the last row, argmax" moment, on the phone.
5. `registryDeclaresHonestCapabilities` `.unit` — `BackendRegistry.all` contains `.appleFM` *without* `.logits/.logprobScoring/.tokenAccess/.swappableWeights` and the Core AI backend *with* all of them. This test pins the architecture; if Apple later exposes logprobs in FM, changing this test is a deliberate act.

**First moves.** (1) On the Mac: clone `apple/coreai-models`, then `uv run coreai.llm.export Qwen/Qwen3-0.6B --platform iOS` (iOS exports fix the context length at export time — use 4096: MATH prompts are short and the book caps generation at 2048 new tokens). Inspect the produced bundle in Xcode (function signatures, tensor shapes — this replaces the book's appendix C source-reading). (2) Add the `coreai-models` Swift package (`CoreAILM` product) to the project. (3) Run the book's ch. 2 notebook once in Python on the Mac so the reference behavior is familiar.

---

### Chapter 2 — Generating text with a pretrained LLM (pp. 18–56)

**Book.** Environment setup; tokenizer round-trips (Qwen3 BPE, ~151,936 vocab); loading Qwen3-0.6B-base; the autoregressive loop (full-sequence forward → last-position scores → argmax → append); a streaming greedy `generate` with EOS/max-token stopping; a stats helper (elapsed, tokens/sec, peak memory); KV caching (≈5–6× speedup, O(n²)→O(n) framing); `torch.compile`. Exercises 2.1 (tokenize unknown/multilingual words), 2.2 (rerun on other devices, observe output divergence).

**Amendments.**
- pip/uv + PyTorch → SPM + Core AI runtime. Device selection (`get_device`) → Core AI schedules across CPU/GPU/ANE itself; our analog is *measuring*, not choosing.
- The tokenizer ships inside the exported bundle (HF `tokenizer.json`). Wrap it as `ReasoningTokenizer` (encode/decode/eos/vocabSize). Verify against fixtures rather than trusting silently.
- The book's from-scratch generate loop maps to `CoreAIDecoder`: prefill once, then single-token `decodeStep` against the stateful graph. The KV cache is not an optimization you add here — the exported iOS graph *is* stateful — so the book's cache-vs-no-cache comparison becomes a **prefill-equivalence** test (below) plus a throughput measurement.
- `torch.compile` → Core AI ahead-of-time compilation / on-device specialization. The analog experiment is cold-load vs. warm-load time.
- bfloat16 → int4/palettized weights on iOS. Consequence: outputs will NOT match the book's printed outputs token-for-token. All parity is against goldens recorded from the *same exported artifact* on the Mac (§3), never against PyTorch bf16.

**Failing tests — `Ch02_GenerationTests`:**

1. `tokenizerRoundTripIsExact` `.unit` (once tokenizer wrapper exists; the fixture file itself makes this runnable off-device against the copied `tokenizer.json`) — for every string in `tokenizer_cases.json`, `decode(encode(s)) == s`.
2. `tokenizerIDsMatchReference` `.parity` — `encode(s)` equals the fixture IDs exactly, per case. Catches wrong tokenizer file, wrong special-token config.
3. `greedyDecodeMatchesMacGolden` `.device .parity` — 32 greedy tokens for the fixture prompt equal `greedy_golden_qwen3base.json`. Tolerated divergence: none by default; if ANE/GPU nondeterminism surfaces, relax to "longest common prefix ≥ 24" and log the tail — record the decision in `DIVERGENCES.md`.
4. `prefillEqualsPrefillPlusStep` `.device` — logits of `prefill(p + [t])` vs `prefill(p)` then `decodeStep(t)`: max |Δ| below a stated tolerance (start 1e-2 for quantized fp16 graphs; tighten empirically). This is the book's KV-cache-correctness claim, restated for a stateful graph.
5. `eosStopsGeneration` `.unit` — drive the greedy loop with a `MockTokenLevelModel` that emits EOS at step 5; loop returns 5 tokens, not `maxNewTokens`.
6. `maxNewTokensRespected` `.unit` — mock never emits EOS; loop returns exactly the cap.
7. `streamYieldsIncrementally` `.device` — first `GenerationEvent` arrives before the stream finishes; event count == generated token count.
8. `statsArePopulated` `.device` — `GenerationResult` from a 64-token greedy run has `tokensPerSecond > 0`, `wallTime > 0`, and logs them via `RunLogger`. No absolute thresholds — thermal variance makes them flaky; the phone-vs-Mac-vs-book-table comparison is analysis, not assertion.
9. `warmLoadNotSlowerThanCold` `.device .heavy` — load model twice in-process/off-disk; second load `<=` first (specialization cache). Informational; allow equality.
10. `fmGreedyIsDeterministic` `.device` — two Track-A calls, same prompt, `.greedy`: identical text.
11. `fmMaxTokensRespected` `.device` — `maximumResponseTokens: 16` yields a visibly truncated response (assert on rough character bound, not token count — Track A hides tokens; note the asymmetry in the report).

**Exercises.** 2.1 → covered by the fixture set (include invented words + at least one non-Latin script; assert round-trip). 2.2 → becomes `crossDeviceGreedyComparison` `.heavy .parity`: same artifact, same prompt on iPhone vs Mac CLI; report first divergence index (may be ∞ — good). Write the observed divergence behavior into the essay: this is the on-device version of the book's CPU/CUDA/MPS nondeterminism note.

**First moves.** Get test 1–2 green before anything else — every later chapter trusts the tokenizer. Then build `CoreAIDecoder` against the real package API (R2), get 3–4 green, and only then wrap the high-level `generate`.

---

### Chapter 3 — Evaluating reasoning models (pp. 57–93)

**Book.** Builds the math verifier used for the whole rest of the book: `extract_final_candidate` (last `\boxed{…}`, with fallbacks: last plain number → full text / number-only / none), `normalize_text` (strip chat special tokens and multiple-choice labels, degree signs, `\left/\right`, spacing macros; `\dfrac/\tfrac→\frac`; unicode superscripts → `**`; `\sqrt{a}→sqrt(a)`; `\frac{a}{b}→(a)/(b)`; `^→**`; mixed numbers; thousands separators; strip braces; lowercase), SymPy-based equivalence with guards (skip inputs >2000 chars; catch parser errors), `grade_answer` (normalized string equality, else symbolic equivalence), a test-case battery, a strict prompt template demanding a boxed answer (§3.9 `render_prompt`), MATH-500 loading (500 problems: `problem/answer/solution/level/subject/unique_id`), and the end-to-end eval loop with progress/ETA. Notes: the base model scores ≈15% on MATH-500 with this template and is *very* prompt-sensitive (no template ≈ +50% relative for base, large drop for the reasoning variant; "Problem:" vs "Question:" shifts results double-digits). Exercises 3.1–3.4.

**Amendments.**
- **No SymPy in Swift.** Replace with a two-stage grader mirroring the book: (1) normalized-string equality; (2) a small exact-arithmetic evaluator `MathExpr` over the grammar the book's normalizer actually emits: integers, decimals, rationals `(a)/(b)`, `sqrt(n)`, `**` powers with integer exponents, unary minus, `+ - * /`, π as a symbol, and tuples like `(3, pi/2)` compared element-wise. Use exact rational arithmetic (Int128 or arbitrary precision for numerator/denominator) with a documented decimal-comparison rule (exact rationalization of finite decimals). Anything outside the grammar → fall back to string equality, matching the book's "parser returns None → not equal unless strings matched" behavior.
- The **contract** is not "reimplement SymPy," it's "agree with the book's grader on realistic inputs": that's what `verifier_corpus.json` pins.
- Datasets: bundle `math500_test.json` and `dev25.json` as test/app resources (MATH is MIT-licensed; fine for this use). Loader validates schema.
- Eval harness: async, strictly sequential per backend (one model instance; the phone is not a GPU farm), emits an `EvalReport` JSON (backend, promptVariant, sampling spec, per-problem verdict + token count + latency, aggregate accuracy, avg response length) into Application Support, and the app renders past reports.

**Failing tests — `Ch03_VerifierTests` (almost all `.unit` — this chapter is the pure-Swift TDD heartland and should be built strictly red→green):**

1. `extractsLastBoxed` — multiple boxed values → last one wins; strips `$`, whitespace; keeps inner punctuation.
2. `extractFallbackLastNumber` — no box → last number token (incl. fractions, decimals, scientific notation per the book's regex intent).
3. `extractFallbackModes` — `numberOnly` returns empty string when no number; `none` returns empty when no box.
4. `normalizeFractionForms` — `\dfrac{14}{3}`, `\frac{14}{3}`, `$14/3$`, `\text{\[\frac{14}{3}\]}` all normalize to `(14)/(3)`.
5. `normalizeSqrtSuperscriptsDegreesThousands` — table-driven over the §3.5 rule list, incl. `x²→x**2`, `45°→45`, `1,234→1234`.
6. `gradeAcceptsEquivalentForms` — (28/6, 14/3) ✓; (0.5, 1/2) ✓; (14/3., 14/3) ✓; tuple `( 3, \frac{\pi}{2} )` vs `(3,pi/2)` ✓.
7. `gradeRejectsNonEquivalent` — (10, 14/3) ✗; (1/3, 2/3) ✗.
8. `graderBoundedOnGarbage` — 5,000-char input: returns a verdict (string-compare path) in < 50 ms, no crash. Mirrors the book's >2000-char guard.
9. `graderMatchesPythonCorpus` `.parity` — 100% agreement with `verifier_corpus.json` verdicts. If a corpus case falls outside the Swift grammar and disagrees, either extend `MathExpr` or (rarely, with justification) move the case to a documented exclusion list in `DIVERGENCES.md`. Target: zero exclusions.
10. `math500BundleLoads` — 500 entries, schema-complete; `dev25StratifiedAcrossLevels` — 5 problems per level 1–5.
11. `promptTemplateSnapshotIsStable` — `PromptTemplates.mathBoxed(question:)` matches a checked-in snapshot transcribed from book §3.9 (R6). Any edit is deliberate.
12. `evalHarnessDev25ProducesReport` `.device .heavy` — greedy run of both backends over `dev25`; assert: report file exists, 25 rows each, accuracy ∈ [0,1], every row has a verdict and latency. **Do not assert an accuracy floor** — the quantized 0.6B base model on a strict template can legitimately be dismal; the report is the artifact.
13. `baselineIsRecordedOnce` `.device .heavy` — writes `Baselines.trackB.greedy.dev25` used by later improvement tests; asserts presence + immutability semantics (re-running appends a new dated record, never overwrites).

**Exercises.** 3.1 → grow `verifier_corpus.json` + matching unit cases (each new tricky format gets both). 3.2 → avg response length already required in `EvalReport`; add `reportIncludesAvgResponseLength` `.unit` against a synthetic report. 3.3 → `MathDataset` accepts any schema-conforming JSON URL/resource; test with a 3-problem synthetic file. 3.4 → `PromptVariant` enum: `.bookDefault`, `.problemLabel` ("Problem:" wording), `.bare` (no template); harness runs per-variant; `.heavy` sweep on dev25 reproduces the book's sensitivity finding directionally (report-only).

**First moves.** Pure TDD: write tests 1–8 and the stubs, then implement extraction → normalization → `MathExpr` → grader in that order. Run `record_fixtures.py` early so test 9 is meaningful. This chapter needs no device time at all until test 12.

---

### Chapter 4 — Improving reasoning with inference-time scaling (pp. 94–135)

**Book.** Three ideas: (1) chain-of-thought prompting — appending a step-by-step instruction measurably changes accuracy; (2) from-scratch sampling — temperature rescaling of logits, softmax, multinomial draw, then a top-p (nucleus) filter: sort descending, keep the minimal prefix whose cumulative probability reaches p (boundary token included), renormalize, sample; both integrated into the streaming generator; (3) self-consistency — sample k answers (T≈0.8, p≈0.9), extract each short answer, majority vote (book's version: ties → no answer; per-sample seeds `seed+i+1` for re-runnable rounds). Results table on MATH-500 incl. cost/time. Exercises 4.1–4.4.

**Amendments.**
- Track B is the from-scratch story: samplers operate on `CoreAIDecoder` logits. Implement `softmax` (max-subtracted, stable), `TemperatureScaler`, `TopPFilter`, and a seeded `MultinomialSampler` over a deterministic RNG you own (e.g. SplitMix64) — never `SystemRandomNumberGenerator` in tests.
- Track A cannot host custom samplers, but `GenerationOptions` exposes greedy / top-k / top-p (`probabilityThreshold`) / temperature / seed. So self-consistency on Track A = k calls with seeds `base+i`. The essay point: identical *procedure*, different *ownership of the mechanism*; and you cannot verify Apple's top-p semantics (e.g. boundary-token rule) from outside — you can only characterize it behaviorally.
- Vote key = `normalize(extract(answer))` so `14/3` and `\frac{14}{3}` pool together. The book votes on raw extracted strings; this is a deliberate, logged divergence (strictly reduces spurious ties).

**Failing tests — `Ch04_InferenceScalingTests`:**

1. `softmaxIsStableAndSumsToOne` `.unit` — logits incl. 1e4-scale values: no NaN/Inf, Σ=1 ± 1e-9.
2. `temperatureReshapesDistribution` `.unit` — logits [2,1,0]: entropy(T=2.0) > entropy(T=1.0) > entropy(T=0.5); exact probabilities for T=0.5 match hand-computed values to 1e-6.
3. `greedyEqualsArgmaxAtTZeroFlag` `.unit` — the generator's `.greedy` path and `argmax` agree on mock logits.
4. `multinomialSamplerIsSeededAndCalibrated` `.unit` — p=[0.7,0.2,0.1], 10,000 draws, fixed seed: exact draw-sequence prefix snapshot (determinism) + empirical frequencies within ±0.02 (calibration).
5. `topPKeepsMinimalNucleus` `.unit` — table-driven: p=1.0 keeps all; tiny p keeps only argmax; boundary case where the cumulative sum crosses p exactly at a token includes that token (book §4.5 semantics); tie handling defined and asserted.
6. `topPRenormalizes` `.unit` — filtered distribution sums to 1.
7. `sampledGenerationReproducibleWithSeed` `.device` — Track B: same seed → identical 64-token sequence; across seeds {1,2,3} at least two distinct sequences.
8. `majorityVotePicksMostFrequent` `.unit`; `majorityVoteTieReturnsNil` `.unit`; `voteKeyIsNormalized` `.unit` — `["\\frac{14}{3}", "14/3", "5"]` → winner `(14)/(3)` with count 2.
9. `selfConsistencyEndToEndBothTracks` `.device .heavy` — k=5 on one MATH problem per track; result carries all samples, counts, winner (or nil), per-sample seeds; Track A path verifies distinct seeds were actually passed.
10. `cotVariantChangesLengthDistribution` `.device .heavy` — dev25, CoT suffix vs. direct: report records both mean token counts; assert the report has both rows (the direction is analysis, not assertion — though the book predicts CoT ≫ direct in length).

**Exercises.** 4.1 → CoT accuracy run on dev25 (and optional overnight MATH-500) recorded against ch. 3 baseline. 4.2 → `.heavy` sweep {T×p} grid on dev25 → report. 4.3 → self-consistency k=3, T=0.9, p=0.9 with **first-appearance tiebreak**: `firstAppearanceTiebreakBreaksTies` `.unit` (answers [13,15,13,15,16] → 13). 4.4 → early stop once an answer exceeds k/2: `earlyStopAfterMajority` `.unit` with a `MockGenerator` scripted to answer [83,83,7,…]; assert only 3 of 5 generations were requested for k=5.

**First moves.** Samplers are pure functions — do them entirely `.unit`-first on synthetic logits before touching the device. Then wire into `CoreAIDecoder`'s loop as a `SamplingSpec` strategy, then the vote layer (also pure), then the two `.heavy` integration runs.

---

### Chapter 5 — Inference-time scaling via self-refinement (pp. 136–178)

**Book.** Two scorers, then a refinement loop. (1) A heuristic scorer: tiered extraction bonuses — a cleanly boxed answer earns the largest bonus (default 2.0), a bare extractable number a smaller one (1.0), raw full-text nothing — plus a brevity term `1.5·exp(−len/500)`; absolute values matter less than the ordering. (2) A model-confidence scorer: teacher-forced per-token probabilities → log-probabilities → **length-normalized mean logprob** of the answer tokens given the prompt (the off-by-one shift — score positions `promptLen−1` through `end−1` predicting tokens `promptLen…end` — is emphasized and easy to botch). (3) Self-refinement: initial answer → critique prompt (question + draft → short critique + fix plan) → refine prompt (question + draft + critique → revised answer with boxed result), optionally iterated, accepting a revision only when the score improves; the book runs it CPU-pinned for reproducibility and notes critiques can be partly wrong yet still steer the fix. Exercises 5.1–5.5 (each scorer as a self-consistency tiebreaker and as best-of-N; heuristic score inside refinement).

**Amendments.**
- Heuristic scorer: pure Swift, both tracks (text-only input; reuses ch. 3 extraction).
- Logprob scorer: **Track B only** — `TokenLevelModel.answerTokenLogprobs(prompt:answer:)` implemented as one teacher-forced pass over `prompt+answer` (prefill and read per-position logits; whether the exported graph returns all-position logits in prefill or requires stepping is an R2 check against the real API — the fallback is decode-stepping through the answer tokens and reading each step's distribution).
- Capability-gate the scorer choice: requesting `.logprob` scoring on Track A must throw `CapabilityError`, and the refinement runner on Track A defaults to the heuristic scorer. That asymmetry is a finding, not a bug.
- The book's CPU-pinning-for-reproducibility note becomes: greedy for refinement generations when comparing across runs, or fixed seeds when sampling.

**Failing tests — `Ch05_ScoringRefinementTests`:**

1. `heuristicPrefersBoxedOverBareNumber` `.unit` — same content ±\boxed → strictly higher score with box; bare-number answer strictly above unparseable text.
2. `heuristicBrevityBreaksTies` `.unit` — two boxed answers, lengths 100 vs 1000 chars → shorter wins; brevity term alone (Δ ≤ 1.5) never outranks the box-vs-number gap.
3. `logprobIndexingOnSyntheticLogits` `.unit` — 5-token vocab, hand-built logits over 4 positions, known answer tokens: mean logprob equals the hand-computed value to 1e-9. This test exists to catch the `promptLen−1` shift.
4. `logprobMeanTimesLengthEqualsSum` `.unit` — ties this chapter's mean to chapter 6's sum on the same synthetic data.
5. `logprobScorerCapabilityGated` `.unit` — Track-A stub + `.logprob` request throws `CapabilityError.logprobUnsupported`.
6. `deviceLogprobMatchesMacGolden` `.device .parity` — fixture (prompt, answer): |device − golden| < 1e-2 (quantized-graph tolerance; tighten if observed drift is smaller).
7. `criticAndRefinePromptsContainSlots` `.unit` — critique prompt embeds question + draft; refine prompt embeds question + draft + critique; snapshot-tested (R6: transcribe wording from book §5.7).
8. `refinementAcceptsOnlyImprovement` `.unit` — `MockGenerator` scripted (draft, revision1, revision2) + mock scorer (−1.2, −0.4, −0.9): final answer is revision1; history records the rejected revision2.
9. `refinementIterationBudgetRespected` `.unit` — iterations=2 → exactly 1 draft + 2 critique/refine rounds requested from the mock.
10. `selfRefinementEndToEndBothTracks` `.device .heavy` — one MATH problem; Track A with heuristic scorer, Track B with logprob scorer; run log persisted with per-iteration scores.

**Exercises.** 5.1/5.3 → `scorerTiebreakResolvesVoteTie` `.unit`: tie between "13" and "15" in a mocked vote; heuristic (5.1) or logprob-via-mock (5.3) breaks it; integration flag on `SelfConsistency`. 5.2/5.4 → `bestOfNSelectsMaxScore` `.unit` on scripted candidates; then a `.heavy` dev25 best-of-N run per scorer. 5.5 → refinement config accepts `scorer: .heuristic` (already covered by 8–10; add the config-parsing assert).

**First moves.** Tests 1–5 are mock-and-math only. The real work is `answerTokenLogprobs` against the actual Core AI decode surface — do test 6 immediately after, because chapters 6 and 8 stand on it.

---

### Chapter 6 — Training reasoning models with reinforcement learning (pp. 179–224)

**Book.** RLVR with GRPO, from scratch and deliberately minimal (clipping and KL deferred to ch. 7). Pipeline per training example: sample G rollouts (temperature+top-p; default G=2–4, `max_new_tokens=256`); reward each rollout with the ch. 3 verifier (1.0 iff the boxed answer grades correct — e.g. rewards [1,1,0,0] → advantages ±0.866); advantages = per-group standardization (subtract group mean, divide by group std + ε; all-equal rewards ⇒ all-zero advantages ⇒ zero gradient — that's Exercise 6.2's point); score each rollout with the **summed** (sequence-level) logprob under the current weights (gradient-tracked; sum, not mean — length normalization would silently rescale the learning signal); loss = −mean(advantage · seqLogprob); AdamW (lr 1e-5), grad-clip 1.0, CSV metrics (loss, mean reward, mean response length), periodic + interrupt-safe checkpoints; reload checkpoints and re-evaluate on MATH-500. Training data: the 12,000-problem MATH split that excludes MATH-500 (`math_full_minus_math500.json`). Exercises 6.1 (add format-aware reward shaping), 6.2 (zero-advantage reasoning).

**Amendments — the honest split.** The iPhone does not train. iOS 27's Core AI is an inference runtime; there is no on-device autodiff/optimizer path here. So chapter 6 splits three ways:

- **(a) All GRPO math in Swift, unit-tested** — rewards, group advantages, the loss *value*, and the sequence-logprob plumbing. These are pure functions over numbers; the phone can compute every quantity in the pipeline except the gradient step.
- **(b) Training runs on the Mac using the book's own Python code, unmodified** (that's the point of R5 — the book is the training harness; MPS or a rented GPU; keep the book's `max_new_tokens=256` and small step counts first — the book's own full runs took ~12 h / ~70 GB on serious hardware, so treat Mac RLVR as demonstrative, and let chapter 8 carry the big accuracy win).
- **(c) Checkpoints come back to the phone.** `tools/export_checkpoint.py`: load the book's `Qwen3Model` state_dict → map weights into `transformers` `Qwen3ForCausalLM` → `save_pretrained` → `coreai.llm.export` the local path with the same iOS settings as the base export. Then the on-device **A/B eval harness** compares base vs. step-N artifacts on dev25: accuracy, mean response length (RLVR characteristically lengthens responses — the book's metrics show it), latency.
- Bonus that keeps the phone genuinely in the loop: `sampleRollouts` runs **on-device** (ch. 4 samplers), so rollout collection + reward computation is demonstrable on the iPhone even though the weight update is not. (Phone-collected rollouts feeding Mac updates is a stretch goal, not specced here.)

**Failing tests — `Ch06_GRPOTests`:**

1. `rewardIsVerifierVerdict` `.unit` — rollout text with correct boxed answer → 1.0; wrong/unboxed per fallback rules → 0.0 (delegates to ch. 3 grader; test the adapter).
2. `advantagesStandardizePerGroup` `.unit` — rewards [1,1,0,0] → [+0.866, +0.866, −0.866, −0.866] ± 1e-3 (sample std + ε, matching the book's figures); [1,0] → [+0.707, −0.707].
3. `allEqualRewardsZeroEverything` `.unit` — [0,0,0,0] and [1,1,1,1] → zero advantages and loss == 0 (Exercise 6.2 as executable knowledge; include the "why desirable" answer as a doc comment).
4. `grpoLossOnToyValues` `.unit` — advantages [1,−1], seqLogprobs [−5,−20] → loss = −((1·−5)+(−1·−20))/2 = **−7.5** exactly. Sign conventions pinned forever.
5. `seqLogprobIsSumNotMean` `.unit` — same synthetic data as ch. 5 test 4; asserts the RL path uses the sum.
6. `rolloutSamplerProducesGroup` `.device` — G=4 on one training problem: 4 completions, distinct per-rollout seeds (`base+i+1` like the book), each with `genLen`, `reward`, extracted answer recorded.
7. `deviceSeqLogprobMatchesMacGolden` `.device .parity` — summed variant of ch. 5's golden.
8. `grpoStagePipelineComputesLossOnDevice` `.device` — full stage pass on one problem (rollouts → rewards → advantages → seqLogprobs → loss value), returns the same result-bundle shape as the book's single-step function (loss, rewards, per-sample metadata). No optimizer — value only.
9. `combinedRewardShaping` `.unit` — Exercise 6.1: `reward = w_c·correctness + w_f·format` (format defined in ch. 7), weights configurable, result clamped to a documented range; table-driven.
10. `checkpointABEvalReport` `.device .heavy .milestone` — given two artifacts (base + any RLVR step-N), harness emits a comparison report (per-problem verdict deltas, accuracy pair, mean-length pair) and asserts the two models are not byte-identical in behavior (≥1 differing output on dev25). Red until the first Mac training run + export lands.

**First moves.** Tests 1–5 the same afternoon (pure math). Then 6–8 on device. Then the Mac loop: run the book's ch. 6 code for ~50 steps to produce a checkpoint whose *existence* (not quality) turns test 10's pipeline green-able; quality comes later or from ch. 8.

---

### Chapter 7 — Improving GRPO for reinforcement learning (pp. 225–266)

**Book.** What longer GRPO runs reveal and how to stabilize them: read the metrics CSV (loss, mean reward, response length; then advantage statistics and policy entropy; plots); **clipped policy ratios** — ratio = exp(newLogp − oldLogp), objective uses min(ratio·A, clip(ratio, 1±ε)·A); a **KL penalty** against a frozen reference policy — `κ·mean(logp − refLogp)`, plus an importance-weighted variant, with the note that many current math-RLVR recipes drop KL entirely; and an explicit **format reward** for `<think>…</think>`: the base Qwen3 tokenizer lacks the tags (they tokenize to sub-words) but has reserved slots, so the tags are added as special tokens with IDs 151667/151668 (or use the reasoning-variant tokenizer, which has them natively); `reward_format` returns 1.0 iff the *generated* region contains `<think>` before `</think>`; combine with correctness. Exercises 7.1 (test the format reward), 7.2 (make it conditional).

**Amendments.**
- Ratio/KL/entropy math → pure Swift, `.unit`-tested; these functions also power a later "training-run inspector" screen (Swift Charts over the Mac CSVs — a taste artifact, but the *parser* is the tested unit; UI stays untested).
- Entropy on live logits is a genuinely on-device capability Track A can never offer: compute next-token policy entropy from `CoreAIDecoder` logits during generation and surface it in `RunLogger` (per-step entropy traces of the base vs. RLVR vs. distilled models make a great figure).
- `<think>` tokens: export the **reasoning-variant tokenizer path** where think-tags are needed (ch. 8), and on the base path assert the bundle's tokenizer state explicitly rather than mutating it at runtime; if tag-augmentation of the base tokenizer is required, do it at **export time** (tokenizer resource), never in Swift.
- `reward_format` operates on token IDs and `promptLen` exactly like the book (occurrences inside the prompt don't count).

**Failing tests — `Ch07_GRPOImprovementsTests`:**

1. `policyRatioAndClipRule` `.unit` — table-driven over (A sign, ratio, ε): e.g. A=+1, ratio=1.5, ε=0.2 → objective term uses 1.2; A=−1, ratio=0.5, ε=0.2 → uses 0.8·A = −0.8 vs unclipped −0.5 → min picks −0.8; exact values.
2. `klPenaltyValueAndSign` `.unit` — synthetic logp/refLogp vectors: plain and importance-weighted variants match hand computation; κ=0 disables.
3. `entropyBounds` `.unit` — uniform over V → ln V ± 1e-9; one-hot → 0; random distributions ∈ (0, ln V).
4. `liveEntropyDuringDecode` `.device` — 16 greedy steps on Track B: 16 finite entropy values in [0, ln vocabSize], attached to the run log.
5. `thinkTagsAreSingleTokens` `.unit` — reasoning-tokenizer fixture: `<think>`/`</think>` encode to exactly one ID each, matching bundle metadata (Exercise 7.1's precondition).
6. `formatRewardRequiresOrderedPairInGeneration` `.unit` — cases: ordered pair in generated region → 1.0; reversed → 0.0; missing either → 0.0; tags present only before `promptLen` → 0.0 (Exercise 7.1).
7. `conditionalFormatReward` `.unit` — Exercise 7.2: reward gated by a configurable predicate over the rollout (implement the book-solution's condition after transcribing it from appendix B; test the gating wiring with two predicates).
8. `trainingCSVParserReadsBookSchema` `.unit` — parse `training_metrics_sample.csv` → typed series (step, loss, rewardAvg, avgRespLen); tolerant of the extended-metrics columns ch. 7 adds; round-trips row count.

**First moves.** All of it except test 4 is laptop-speed TDD. Then re-run the Mac training with clipping enabled (the book's ch. 7 run) and point the inspector at the resulting CSV.

---

### Chapter 8 — Distilling reasoning models for efficient reasoning (pp. 267–304)

**Book.** Hard distillation = SFT on teacher text (soft distillation over logits is discussed, not implemented). The teacher data ships with the book: DeepSeek-R1 traces over the 12k MATH training problems (fields incl. the thinking trace and the final content; teacher grades ≈90.6% on the training set and ≈91.2% on MATH-500, vs ≈15.2% for the Qwen3-0.6B base and ≈50.8% for the official 0.6B reasoning variant under the book's template). Pipeline: format each example as `<think>{thinking}</think>\n\n{content}`; render through the reasoning tokenizer's chat template (im_start/im_end, generation prompt, EOS-terminated target); tokenize once, store `token_ids` + `prompt_len`; analyze lengths (mean ≈2,946 tokens, max 42k); **filter to ≤2048 tokens** (12,000 → 6,695); shuffle with seed 123; first 25 examples → validation; **answer-only cross-entropy** — shift by one, compute CE only from position `max(promptLen−1, 0)` onward (loss on the teacher's tokens, not the prompt); standard training loop with periodic val loss; evaluate the distilled student on MATH-500 (the headline: distillation beats the small model's own RLVR). Exercises 8.1 (report split lengths), 8.2 (distill without think tags and compare).

**Amendments.**
- Same trichotomy as ch. 6: **dataset pipeline in Swift** (formatting, tokenizing, filtering, splitting — fully unit-testable and parity-pinned), **SFT on the Mac with the book's code**, **distilled checkpoint exported to the phone** via the same `export_checkpoint.py` path (reasoning-tokenizer variant).
- On-device val loss is real: CE = −mean answer-token logprob, i.e. ch. 5's machinery. The phone can score the base model (and any checkpoint) on the 25-example validation set without any training capability — a satisfying "the math is the same" moment, and a `.parity` anchor for the whole export pipeline.
- The end-state demo: **base vs. RLVR-step-N vs. distilled, all three artifacts on the iPhone 17, same dev25 harness, one chart.** That is the project's money slide.
- Teacher alternatives: the book's shipped DeepSeek-R1 dataset is the default and the safe one. Generating fresh traces with a bigger Core AI model on the Mac (e.g. Qwen3 4B reasoning — appendix D) is a clean stretch. **Do not distill from the Apple system model without first reading Apple's Foundation Models acceptable-use terms** — training other models on its outputs is exactly the kind of thing such terms restrict; check before building, and note the decision in `DIVERGENCES.md`.
- Split parity: load `split_indices.json` (recorded from the book's seeded shuffle) instead of re-implementing Python's RNG (§3).

**Failing tests — `Ch08_DistillationTests`:**

1. `traceFormattingJoinsThinkAndContent` `.unit` — exact `<think>…</think>\n\n…` shape; empty/missing content → thrown error, not empty string.
2. `chatTemplateRenderMatchesPythonFixture` `.parity` — the one fully rendered example in `sft_render_fixture.json`: Swift token IDs and `prompt_len` equal the fixture exactly. This single test transitively validates tokenizer variant, template, special tokens, and EOS handling.
3. `lengthStatsComputed` `.unit` — synthetic examples: mean/min/max with indices, and the `answerOnly` variant (total − promptLen).
4. `filterAtMax2048` `.unit` — synthetic set straddling the boundary: counts of kept/removed; boundary length 2048 is kept (book: "up to 2048").
5. `splitLoadsRecordedIndices` `.unit` — applying `split_indices.json` to an ordered synthetic list of 12,000 IDs reproduces the recorded first-25 validation membership; determinism across runs.
6. `answerOnlyMaskIndices` `.unit` — promptLen ∈ {0, 1, 5}: first scored logit index = max(promptLen−1, 0); token/target off-by-one on a 6-token toy matches hand layout.
7. `ceEqualsNegativeMeanLogprobOnToy` `.unit` — same synthetic logits as ch. 5 test 3: CE(answer) == −mean(answerLogprobs) ± 1e-9.
8. `deviceValLossNearMacGolden` `.device .parity` — base-model mean CE over 3 recorded validation examples vs. Mac golden within 2e-2 (quantized tolerance; tighten empirically).
9. `distilledVsBaseComparisonReport` `.device .heavy .milestone` — the ch. 6 A/B harness pointed at (base, distilled): report exists, both accuracy figures + mean lengths present. Red until the Mac SFT run + export lands.
10. `distilledImprovesOnDev25` `.device .heavy .milestone` — distilled accuracy strictly greater than the recorded base baseline on dev25. This is the project's definition of done; it stays red until it isn't.

**Exercises.** 8.1 → extend test 3's stats into the real split report (train vs. val length summaries persisted). 8.2 → pipeline flag `stripThinkTags`; `strippedVariantOmitsTags` `.unit`; plus a second Mac SFT run and a three-way `.heavy` comparison (with-tags vs. without vs. base).

**First moves.** Tests 1–7 before any training. Then the Mac SFT run on the ≤2048-token subset (this is the *cheap* training chapter — hours, not days), export, and chase tests 8→9→10 in order.

---

## 5. Appendices mapping

- **Appendix A (references)** — no adaptation; mine it for the essay's related-work section.
- **Appendix B (exercise solutions)** — when adapting an exercise, transcribe the book's solution intent into the corresponding test's doc comment (esp. 6.2's zero-advantage rationale and 7.2's exact condition).
- **Appendix C (Qwen3 source, ~0.6B: 28 blocks, GQA, RMSNorm, 1024-dim embeddings, 151,936-token output head)** — you don't port this. The from-scratch model code is replaced by the exported graph; the appendix's role (knowing your model's anatomy) is replaced by inspecting the `.aimodel` in Xcode (function signatures, tensor shapes, context length, quantization) plus a `.unit` test asserting the bundle metadata matches expectations (`vocabSize == 151936`, context == 4096, expected variant).
- **Appendix D (larger LLMs, e.g. Qwen3 4B)** — directly supported: the export registry resolves per-model presets. A 4-bit 4B is a multi-GB artifact; treat it as Mac-first, iPhone-17-maybe (memory entitlement, thermals), and a clean second data point for the essay's scaling story. Not specced into tests; add a `BackendID` case when attempted.
- **Appendix E (batching/throughput)** — iOS LLM exports are effectively batch-1, latency-oriented; the honest on-device analog is measuring sustained tokens/sec across a long eval (thermal story) and noting that self-consistency's "parallel sampling" is sequential on a phone. Mac CLI is where any true batching experiment lives. Report-level, no tests.
- **Appendix F (other eval methods)** — optional stretch: MMLU-style letter-choice extraction (extend the ch. 3 extractor for A–D answers + accuracy) is a small, well-scoped addition; "LLM-as-judge" has a fun inversion here — the Apple system model judging the open-weights model's explanations on-device. Spec tests only if picked up.
- **Appendix G (chat interface)** — the existing demo app already is one, and `LanguageModelSession` gives Track A multi-turn transcripts natively; a Track-B chat mode via the `CoreAILanguageModel`/session adapter is a UI feature, not part of this test plan.

## 6. Constraints, risks, and honest caveats

1. **Quantization ≠ the book's numbers.** iOS exports are 4-bit-ish; the book's tables are bf16. Expect lower absolute accuracy on-device. Every claim in this project is on-device-vs-on-device (or device-vs-Mac on the *same artifact*); never compare a device number to a book table without saying so.
2. **Fixed context at export (iOS).** 4096 chosen above. Chapter-8 sequences were filtered to ≤2048 for training anyway; eval prompts + 2048 generated tokens fit. If a prompt+generation would overflow, the harness must truncate generation and mark the row, not crash.
3. **Thermals and app lifecycle.** dev25 × multi-sample × 2048 tokens is tens of minutes of sustained inference: run plugged in, keep the app foregrounded with idle-timer disabled (Foundation Models unloads in background; long Core AI runs shouldn't assume background execution either). `.heavy` tests assume this.
4. **Memory.** Qwen3-0.6B 4-bit (~0.5 GB weights + KV + runtime) is comfortable on iPhone 17; the FM system model is loaded by the OS on demand (~1.2 GB class). Don't hold both backends' sessions hot simultaneously unless measurement shows headroom; the harness runs tracks sequentially.
5. **Foundation Models guardrails.** Math is safe territory, but the system model can refuse or rate-limit in ways the open model won't; the harness records refusals/errors as their own verdict category rather than "wrong".
6. **Determinism.** Track B greedy on one artifact/device should be stable; cross-hardware (ANE/GPU/Mac) may drift — hence golden-with-tolerance and `DIVERGENCES.md`. Track A: use `.greedy` or explicit seeds; treat its internals as characterizable, not inspectable.
7. **API youth.** Core AI is a June-2026 API; expect beta churn between Xcode 27 seeds. R2 (read the real package) over this document wherever they disagree — then update this document.
8. **Licensing/ToS.** MATH/MATH-500: MIT — bundling fine. Qwen3 weights: Apache-2.0 — exporting/redistributing converted artifacts fine. Book's teacher dataset: use per the book repo's terms on the Mac; only derived checkpoints ship to the phone. Apple FM outputs as training data: check acceptable-use first (ch. 8 note). The book's *code* (Apache-2.0 repo) is the Mac-side reference; the Swift code here is a clean-room reimplementation from the book's descriptions, which is both the license-clean and the pedagogically-correct path.
9. **What the phone provably cannot do in this plan:** weight updates (ch. 6–8 training) and any logit-level work on the Apple system model (ch. 4 samplers, ch. 5 logprob scorer, ch. 6–8 entirely, on Track A). Those boundaries are findings — the capability matrix in §1 is the essay skeleton.

## 7. Build order

- **M0** — Package scaffolding, tags, stubs, all suites compiling red; Mac export done; Ch01 green; Ch02 tests 1–4 green.
- **M1** — Ch02 fully green; Ch03 verifier green through the parity corpus; first dev25 baseline recorded (both tracks).
- **M2** — Ch04 samplers + self-consistency green; first accuracy-improvement report (CoT / SC vs. baseline). ← *M0–M2 is a self-contained, demoable slice: from-scratch decoding + verified evaluation + inference-time scaling on a phone, with the FM-vs-open-weights comparison built in.*
- **M3** — Ch05 scorers + refinement green; logprob parity anchored.
- **M4** — Ch06/07 math green on device; first Mac RLVR checkpoint exported; A/B harness produces its first real comparison (milestone test 6.10 green).
- **M5** — Ch08 pipeline green; Mac SFT run; distilled artifact on device; chase 8.9 → 8.10 (the definition of done).

## 8. What to tell Claude Code, verbatim

> Read this file top to bottom. Apply R1–R6. Create the `ReasoningKit` package, tags, mocks, and stubs, then write every test named in §4 exactly as specced (names, tags, tolerances, table cases), so the whole suite compiles and runs red under the `UnitOnly` plan with `.device/.parity/.heavy` tests skipping cleanly when artifacts or hardware are absent. Generate `tools/record_fixtures.py` and `tools/export_model.sh` with TODO markers where the book's package supplies reference behavior. Do not implement production logic beyond stubs unless a test's "First moves" section says the implementation is part of the same milestone. When you touch Core AI APIs, consult the coreai-skills plugin and the real package source first.
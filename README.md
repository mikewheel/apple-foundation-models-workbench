# Apple Foundation Models Workbench

Experiments in how much you can get out of **Apple's built-in on-device
language model** — the one that ships with iOS, reached through the Foundation
Models framework. No remote APIs, no downloaded weights: every token in this
repo is generated on the device in your hand (or the Mac on your desk).

Three parts, one question:

| Part | What it is |
|---|---|
| [**ReasoningLab**](ReasoningLab/) | The flagship demo app: does inference-time technique measurably improve the on-device model at math? |
| [**ReasoningKit**](ReasoningKit/) | The Swift package underneath: a book-faithful math verifier, the reasoning techniques, the eval harness, and the test suite that keeps them honest |
| [**PocketLLM**](app/) | An earlier, self-contained chat app for the same model, with MCP tool calling |

## The question

Sebastian Raschka's *Build a Reasoning Model (From Scratch)* (Manning, 2026)
improves a small open model three ways: smarter prompting and sampling at
inference time, reinforcement learning, and distillation. Apple's model can't
be trained and hides its internals (no logits, no token IDs, no weights), so
only the first family applies — and that narrowing *is* the project:

> **How far can inference-time technique alone push a model you cannot open?**

This repo adapts the book's evaluation protocol and its inference-time
techniques (chapters 3–5) to the Apple stack, treats the book's own Python
code as the reference implementation, and measures everything on the book's
MATH-500 benchmark. Where we deviate from the book, deliberately or by
necessity, it's recorded in [DIVERGENCES.md](DIVERGENCES.md) with the test
that pins the behavior.

## Current state

Everything below is implemented, tested, and running:

- **The verifier agrees with the book's, provably.** Answer extraction,
  LaTeX normalization, and mathematical-equivalence grading are ports of the
  book's Python (`rasbt/reasoning-from-scratch`, Apache-2.0), pinned by a
  recorded corpus of 101 cases *graded by the book's actual code* —
  101/101 agreement, zero exclusions. Accuracy numbers here mean the same
  thing the book's numbers mean.
- **The techniques**: chain-of-thought prompting, self-consistency voting
  over seeded samples (with tie handling and early stopping), best-of-N under
  the book's heuristic scorer, and self-refinement — composed behind one
  configurable pipeline.
- **The harness**: full MATH-500 (bundled, MIT-licensed) plus a fixed
  25-problem stratified dev subset; sequential evaluation with per-problem
  latency, refusals tracked separately from wrong answers, and append-only
  baselines/reports/run logs.
- **First real numbers** (this Mac's Apple Intelligence model, greedy, the
  book's prompt template, dev25): **68% out of the box** (17/25), ~12 s and
  ~890 characters per response, no refusals. The book's same-size open model
  manages ~15% under this protocol — Apple's model starts strong, which makes
  the enhancement question genuinely open rather than rhetorical.
- **Tests**: seven Swift Testing suites, all green — run `just kit-test` for
  the current count — plus device tests that ran against the live model, with
  heavy dev25/MATH-500 runs gated behind `REASONINGKIT_RUN_HEAVY=1`. One deliberately red
  milestone test remains: *the best enhancement configuration must beat the
  recorded greedy baseline on dev25*. It stays red until the experiments say
  otherwise — that's the project's definition of done.

## ReasoningLab — the demo app

A self-contained iOS 27 app (iPhone 17 class). One screen flow:

1. **Pick a dataset** — Dev 25 (a coffee-break run) or the full MATH-500
   (hours; keep the phone plugged in).
2. **Configure the enhanced arm** — every knob the book turns and nothing
   else: prompt template variant, editable chain-of-thought wording,
   temperature / top-p / seed, self-consistency k + tie handling + early
   stop, best-of-N, refinement rounds, response cap. Each control cites its
   book section, and a built-in **guide** explains every knob in plain
   language for the technically-curious non-LLM-expert.
3. **Run** — every problem is answered twice: once by the model out of the
   box (plain template, greedy), once by your enhanced pipeline. Live score
   race, progress and ETA, battery/thermal telemetry, and a graceful Stop
   that keeps partial results.
4. **Dig in** — per-problem verdicts with filters ("arms differ" is where
   the insight lives), run-level metrics (wall time, model calls, chars/sec,
   battery drop, peak thermal state), and a KaTeX-typeset drill-down showing
   the question, expected answer, both full responses, and a trace of what
   the pipeline did. Math rendering is bundled KaTeX — fully offline.

```bash
just lab-sim     # build + launch in the iOS 27 simulator
just lab-flash   # build + install + launch on a connected iPhone
```

> **First device install:** provisioning a new bundle ID from the command
> line needs Xcode to mint a profile once. Open
> `ReasoningLab/ReasoningLab.xcodeproj` in the Xcode 27 beta, confirm the
> signing team, and Run to your phone one time; `just lab-flash` works
> headlessly after that.

## ReasoningKit — the package

All logic lives here, behind a small honest interface: `TextGenerator` is
text-in/text-out plus the sampling knobs Apple actually exposes, and
`BackendCapabilities` *names* what the API withholds (logits, logprobs,
token access, swappable weights) so techniques that need them fail loudly —
`ScorerFactory` throws rather than silently substituting a weaker scorer.
That boundary is pinned by tests; if Apple ever exposes more, two failing
pins will say so.

```bash
just kit-test        # UnitOnly plan — pure Swift, runs anywhere
just kit-test-full   # + device tests (skip cleanly without Apple Intelligence)
just kit-test-heavy  # + dev25/MATH-500 evals and the milestone test
```

Layout: `Verifier/` (extraction, normalization, exact-arithmetic equivalence,
grader), `Scaling/` (prompt templates, self-consistency, best-of-N),
`Scoring/` (heuristic scorer, refinement loop), `Eval/` (datasets, harness,
reports, baselines, the comparison engine driving ReasoningLab), `Metrics/`
(run log). Mac-side: `tools/record_fixtures.py` regenerates the verifier
corpus by running the book's grader (needs sympy) and rebuilds the bundled
datasets.

## PocketLLM — the chat app

The repo's first act: a ChatGPT-style chat client backed only by the
on-device model. Airplane mode still answers. Pick a reasoning effort, set
per-chat system instructions; chats persist via SwiftData. It can also expose
**MCP (Model Context Protocol) servers as tools** to the local model — each
tool's JSON-Schema is bridged to a `GenerationSchema` and handed to the
session, tool calls stream back as collapsible rows. MCP calls are the only
thing that ever touches the network.

```bash
just flash   # iPhone (Release)
just sim     # iOS 27 simulator
just test    # PocketLLM unit tests in the simulator
```

Details worth knowing: hand-authored `objectVersion 77` project (synchronized
folders — new Swift files compile without project edits); `ChatEngine` owns
one `LanguageModelSession` per chat, streams cumulative snapshots, rebuilds
transcripts on reopen; reasoning effort maps to
`ContextOptions.ReasoningLevel` per request. Dependency:
[`modelcontextprotocol/swift-sdk`](https://github.com/modelcontextprotocol/swift-sdk)
pinned at 0.12.1.

## Requirements

- **Xcode 27 beta** (iOS 27 SDK) for both apps — recipes default
  `DEVELOPER_DIR` to `/Applications/Xcode-beta.app`. The ReasoningKit package
  itself builds and unit-tests with stock Xcode 26 (`swift test`).
- **Apple-Intelligence-capable hardware** (A17 Pro / M-series, Apple
  Intelligence enabled) for real generation. Both apps degrade to a clear
  banner without it.

> **Runs need the app open and the screen on.** iOS has no background mode that
> fits hours of sustained inference, so a run pauses when you switch away. The
> app keeps the screen awake, checkpoints as it goes, and can resume an
> interrupted run — the reasoning, the SDK evidence, and the limitations are in
> [BACKGROUND_AND_CHECKPOINTING.md](BACKGROUND_AND_CHECKPOINTING.md).

> **The iOS Simulator cannot actually run the model.** It reports the model as
> *available* and then fails every generation call, so a simulator run of
> ReasoningLab finishes in seconds with every problem marked `error` and a 0%
> score. That's the honest-degradation path working — errors are their own
> verdict, the run still completes and persists — and the results screen says
> so when most rows errored. Real experiments need a device. To exercise the
> UI without a model, `just lab-demo` runs against a scripted stand-in
> (DEBUG-only; it compiles out of Release builds).
- [`just`](https://github.com/casey/just) for the recipes; `python3` + sympy
  only if you regenerate the verifier corpus.

## Provenance and history

The project was built test-first from a detailed adaptation plan, then
deliberately narrowed to the Apple-only scope, then implemented. The retired
planning document (including the original two-track design that paired
Apple's model with an open-weights Qwen3-0.6B via Core AI) is preserved in
git history:

```bash
git show 69d5b08:REASONING_MODEL_TDD_PLAN.md
```

[DIVERGENCES.md](DIVERGENCES.md) is the living ledger: scope rationale, every
deliberate divergence from the book, plan corrections we caught by *running*
the book's code, and two book errata found along the way. The book's own
repository is the licensed reference for the verifier port (Apache-2.0, ©
Sebastian Raschka); MATH-500 is MIT-licensed; the book's *text* is quoted
nowhere in the app — the in-app guide is original wording.

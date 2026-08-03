# Apple Foundation Models Workbench

Every iPhone and Mac with Apple Intelligence ships with a small language
model built into the operating system. This repo is an extended experiment in
how much you can get out of it: no cloud APIs, no downloaded weights, every
token generated on the device in your hand (or the Mac on your desk).

The centerpiece is a question borrowed from Sebastian Raschka's book *Build a
Reasoning Model (From Scratch)* (Manning, 2026). The book takes a small open
model and makes it better at math three ways: smarter prompting at answer
time, reinforcement learning, and distillation. Apple's model can't be
trained and its internals are sealed, so only the first family of techniques
applies here — and that narrowing *is* the experiment:

> **How far can inference-time technique alone push a model you cannot open?**

## What's in the repo

| Part | What it is |
|---|---|
| [**ReasoningLab**](ReasoningLab/) | An iPhone app that runs the experiment. Every math problem is answered twice — once by the model out of the box, once through an enhanced pipeline you configure — and both answers are graded live, on the phone. |
| [**ReasoningKit**](ReasoningKit/) | The Swift package underneath: a grader provably faithful to the book's, the enhancement techniques, the evaluation harness, and the test suite that keeps them honest. |
| [**PocketLLM**](app/) | An earlier, self-contained chat app for the same model, with MCP (Model Context Protocol) tool calling. Airplane mode still answers. |

## The state of play

- **The grading is trustworthy.** Answer extraction, normalization, and
  mathematical-equivalence checking are ports of the book's Python, pinned by
  101 recorded cases graded by the book's actual code — 101/101 agreement.
  Accuracy numbers here mean the same thing the book's numbers mean.
- **Every applicable technique is built**: chain-of-thought prompting,
  self-consistency voting, best-of-N selection under the book's heuristic
  scorer, and self-refinement — composable behind one configuration.
- **First measurement** (author's Mac, greedy decoding, the book's prompt,
  25-problem dev set): **68% out of the box** (17/25). The book's open model
  (Qwen3-0.6B) manages roughly 15% under the same protocol — Apple's model
  starts far ahead, which makes the enhancement question genuinely open.
- **One deliberately failing test defines "done"**: the best enhanced
  configuration must beat that out-of-the-box score. It stays red until the
  experiments say otherwise.

## Documentation

The full documentation is a browsable site built from [docs/](docs/) —
including a plain-English explanation of the whole experiment for readers
who've never seen the project. Read it at
**<https://mikewheel.github.io/apple-foundation-models-workbench/>**, or
build it locally:

```bash
python3 -m venv .venv && .venv/bin/pip install -r docs/requirements.txt
just docs-serve   # → http://localhost:8000
```

Good starting points: [the experiment in plain
English](docs/the-experiment.md), [getting started](docs/getting-started.md),
the [divergence ledger](docs/divergences.md) (every place this project
deviates from the book, with the test that pins it), and [why long runs need
the screen on](docs/background.md).

## Quickstart

You need the Xcode 27 beta (iOS 27 SDK) for the apps,
[`just`](https://github.com/casey/just) for the recipes, and
Apple-Intelligence-capable hardware (A17 Pro / M-series) for real generation.
The ReasoningKit package alone builds and tests with stock Xcode.

```bash
just             # list every recipe
just kit-test    # ReasoningKit's pure-Swift tests — no device, no model needed
just lab-sim     # ReasoningLab in the iOS 27 simulator (UI only — see below)
just lab-flash   # ReasoningLab on a connected iPhone
just flash       # PocketLLM on a connected iPhone
```

Two things worth knowing before you run anything:

- **The iOS simulator cannot run the model.** It reports the model as
  available, then fails every generation call, so a simulator run finishes in
  seconds with every problem marked `error` and a 0% score. That's the app
  degrading honestly, not a bug. `just lab-demo` drives the same UI with a
  scripted stand-in model instead.
- **Long runs keep the app open and the screen on.** iOS has no background
  mode that fits hours of sustained inference. The app keeps the screen
  awake, saves progress as it goes, and can resume an interrupted run —
  [docs/background.md](docs/background.md) has the full story and the
  receipts.

## Attribution and licenses

The verifier is ported from the book's own repository,
[`rasbt/reasoning-from-scratch`](https://github.com/rasbt/reasoning-from-scratch)
(Apache-2.0, © Sebastian Raschka), which also graded the parity corpus.
MATH-500 is MIT-licensed. Aside from the book's prompt templates — transcribed
verbatim because the experiment requires it — the book's *text* is quoted
nowhere in the apps; every in-app explanation is original wording. The
project's original planning
document is retired but preserved in git history:
`git show 69d5b08:REASONING_MODEL_TDD_PLAN.md`.

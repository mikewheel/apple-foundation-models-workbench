# Apple Foundation Models Workbench

Experiments in how much you can get out of **Apple's built-in on-device
language model** — the one that ships with iOS, reached through the Foundation
Models framework. No remote APIs, no downloaded weights: every token in this
project is generated on the device in your hand (or the Mac on your desk).

Sebastian Raschka's *Build a Reasoning Model (From Scratch)* (Manning, 2026)
improves a small open model three ways: smarter prompting and sampling at
inference time, reinforcement learning, and distillation. Apple's model can't
be trained and hides its internals — no logits, no token IDs, no weights — so
only the first family applies, and that narrowing *is* the project:

> **How far can inference-time technique alone push a model you cannot open?**

The book's evaluation protocol and its inference-time techniques (chapters
3–5) are adapted to the Apple stack, the book's own Python code is treated as
the reference implementation, and everything is measured on the book's
MATH-500 benchmark. Where this project deviates from the book, deliberately or
by necessity, it's recorded in the [divergences ledger](divergences.md) with
the test that pins the behavior.

## Three parts, one question

::::{grid} 1 1 3 3
:gutter: 3

:::{grid-item-card} 🧪 ReasoningLab
:link: reasoninglab
:link-type: doc
The flagship demo app. Every MATH-500 problem is answered twice — model out of
the box vs. your enhanced pipeline — in a live score race on your iPhone.
:::

:::{grid-item-card} ⚙️ ReasoningKit
:link: reasoningkit
:link-type: doc
The Swift package underneath: the book-faithful verifier, the techniques, the
eval harness, and the test suite that keeps them honest.
:::

:::{grid-item-card} 💬 PocketLLM
:link: pocketllm
:link-type: doc
The repo's first act: a self-contained chat app for the same model, with MCP
tool calling. Airplane mode still answers.
:::

::::

## Where things stand

Everything below is implemented, tested, and running:

- **The verifier agrees with the book's, provably.** Answer extraction, LaTeX
  normalization, and equivalence grading are ports of the book's Python,
  pinned by a recorded corpus of 101 cases *graded by the book's actual code*
  — 101/101 agreement, zero exclusions. Accuracy numbers here mean the same
  thing the book's numbers mean.
- **The techniques**: chain-of-thought prompting, self-consistency voting over
  seeded samples, best-of-N under the book's heuristic scorer, and
  self-refinement — composed behind one configurable pipeline.
- **The harness**: full MATH-500 plus a fixed 25-problem stratified dev
  subset, with per-problem latency, refusals tracked separately from wrong
  answers, and append-only baselines, reports, and run logs.
- **First real numbers** (this Mac's Apple Intelligence model, greedy, the
  book's prompt template, dev25): **68% out of the box** (17/25), ~12 s and
  ~890 characters per response, no refusals. The book's same-size open model
  manages ~15% under this protocol — Apple's model starts strong, which makes
  the enhancement question genuinely open rather than rhetorical.
- **One deliberately red milestone test**: *the best enhancement configuration
  must beat the recorded greedy baseline on dev25*. It stays red until the
  experiments say otherwise — that's the project's definition of done.

## Provenance

The project was built test-first from a detailed adaptation plan, then
deliberately narrowed to the Apple-only scope, then implemented. The retired
planning document is preserved in git history
(`git show 69d5b08:REASONING_MODEL_TDD_PLAN.md`), and the
[divergences ledger](divergences.md) is the living record: scope rationale,
every deliberate divergence from the book, plan corrections caught by
*running* the book's code, and two book errata found along the way.

The book's repository
([`rasbt/reasoning-from-scratch`](https://github.com/rasbt/reasoning-from-scratch),
Apache-2.0, © Sebastian Raschka) is the licensed reference for the verifier
port; MATH-500 is MIT-licensed; the book's *text* is quoted nowhere in the
apps — the in-app guide is original wording.

```{toctree}
:hidden:
:caption: Using the workbench

getting-started
reasoninglab
reasoningkit
pocketllm
```

```{toctree}
:hidden:
:caption: Method & fidelity

divergences
Foreground runs & checkpointing <background>
```

```{toctree}
:hidden:
:caption: Tooling

python-tools
maintaining
```

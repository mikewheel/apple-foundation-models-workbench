# Apple Foundation Models Workbench

Every iPhone and Mac with Apple Intelligence ships with a small language
model built into the operating system. This project is an extended experiment
in how much you can get out of it: no cloud APIs, no downloaded weights,
every token generated on the device in your hand.

The question comes from Sebastian Raschka's *Build a Reasoning Model (From
Scratch)* (Manning, 2026), which improves a small open model at math three
ways: smarter prompting at answer time, reinforcement learning, and
distillation. Apple's model can't be trained and its internals are sealed, so
only the first family applies — and that narrowing *is* the experiment:

> **How far can inference-time technique alone push a model you cannot open?**

New here? **[The experiment, in plain English](the-experiment.md)** explains
the whole project from a standing start — the sealed-box model, the book, the
techniques, and how the grading stays honest.

## Three parts, one question

::::{grid} 1 1 3 3
:gutter: 3

:::{grid-item-card} 🧪 ReasoningLab
:link: reasoninglab
:link-type: doc
The flagship app. Every math problem is answered twice — model out of the
box vs. your enhanced pipeline — in a live score race on your iPhone.
:::

:::{grid-item-card} ⚙️ ReasoningKit
:link: reasoningkit
:link-type: doc
The Swift package underneath: the book-faithful grader, the techniques, the
eval harness, and the test suite that keeps them honest.
:::

:::{grid-item-card} 💬 PocketLLM
:link: pocketllm
:link-type: doc
The repo's first act: a self-contained chat app for the same model, with MCP
(Model Context Protocol) tool calling. Airplane mode still answers.
:::

::::

## Where things stand

- **The grading is trustworthy.** Answer extraction, normalization, and
  equivalence checking are ports of the book's Python, pinned by a recorded
  corpus of 101 cases *graded by the book's actual code* — 101/101
  agreement, zero exclusions. An accuracy number from a phone means the same
  thing as a number from the book.
- **Every applicable technique is built and composable**: chain-of-thought
  prompting, self-consistency voting over seeded samples, best-of-N under
  the book's heuristic scorer, and self-refinement.
- **The harness measures honestly**: refusals and errors are their own
  categories but still count against accuracy; speed is characters per
  second because the API hides token counts; results are append-only. Every
  failure is recorded with its cause and counted, so a spoiled batch can be
  [diagnosed rather than merely noticed](failures.md).
- **First measurement** (author's Mac, greedy decoding, the book's prompt,
  dev25 — the fixed 25-problem subset of MATH-500): **68% out of the box**
  (17/25), roughly 12 seconds and 890 characters per response, no refusals.
  The book's open model (Qwen3-0.6B) manages about 15% under this protocol —
  Apple's model starts far ahead, which makes the enhancement question
  genuinely open rather than rhetorical.
- **One deliberately red test defines "done"**: the best enhanced
  configuration must strictly beat the recorded out-of-the-box baseline on
  dev25. It stays red until the experiments say otherwise.

## Provenance

The project was built test-first from a detailed adaptation plan, then
deliberately narrowed to the Apple-only scope, then implemented. The retired
planning document is preserved in git history
(`git show 69d5b08:REASONING_MODEL_TDD_PLAN.md`), and the
[divergence ledger](divergences.md) is the living record: the scope decision,
every deliberate divergence from the book, plan corrections caught by
*running* the book's code, and two book errata found along the way.

The book's repository
([`rasbt/reasoning-from-scratch`](https://github.com/rasbt/reasoning-from-scratch),
Apache-2.0, © Sebastian Raschka) is the licensed reference for the verifier
port; MATH-500 is MIT-licensed; aside from the book's prompt templates
(transcribed verbatim because the experiment requires it), the book's *text*
is quoted nowhere in the apps — the in-app guide is original wording.

```{toctree}
:hidden:
:caption: Start here

the-experiment
getting-started
```

```{toctree}
:hidden:
:caption: The three parts

reasoninglab
reasoningkit
pocketllm
```

```{toctree}
:hidden:
:caption: Method & fidelity

divergences
Foreground runs & checkpointing <background>
When a run fails <failures>
```

```{toctree}
:hidden:
:caption: Tooling

python-tools
maintaining
```

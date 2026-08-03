# The experiment, in plain English

This page explains the whole project from a standing start. No prior
knowledge of language models is assumed — where a term of art is unavoidable,
it's defined on the spot.

## The model in your pocket

Every iPhone and Mac that supports Apple Intelligence ships with a small
language model built into the operating system. Apps reach it through a
framework Apple calls **Foundation Models**. It works offline, costs nothing
per request, and never sends your text anywhere.

It is also a sealed box. An app can send text in and get text back, and it
gets a handful of dials:

- **Greedy or sampled.** *Greedy* means the model always picks its
  single most likely next word — ask twice, get the same answer. *Sampled*
  means it rolls dice weighted by likelihood, so answers vary.
- **Temperature** — how adventurous the dice are. Low temperature stays
  close to the model's first instinct; high temperature explores.
- **Top-p** — discard the least likely words before rolling, so variety
  never becomes nonsense.
- **A seed** — a number that fixes the dice rolls, so even a "random" run
  can be reproduced exactly.
- **A response cap** — the maximum length of the reply, measured in
  *tokens* (chunks of a few characters each; the model reads and writes in
  tokens, not letters).

What the box does *not* offer matters just as much: you cannot see the
probabilities behind its choices, you cannot see the tokens themselves, you
cannot read or change its weights, and you cannot train it. The whole model
fits its work in a **4,096-token window** — instructions, question, and
answer combined.

## The book

Sebastian Raschka's *Build a Reasoning Model (From Scratch)* (Manning, 2026)
starts with a small open model — one whose internals you *can* see — and
makes it measurably better at math three ways:

1. **Inference-time techniques** — smarter ways of asking, at answer time:
   better prompts, asking several times and voting, scoring candidate
   answers, asking the model to critique itself.
2. **Reinforcement learning** — actually training the model to reason
   better, using automatically-checked answers as the reward.
3. **Distillation** — teaching a small model to imitate a bigger one.

Families 2 and 3 need things Apple's model doesn't offer — training access
and per-token probabilities. Only family 1 survives contact with the sealed
box. So this project asks a narrower question than the book, on purpose:

> **How far can inference-time technique alone push a model you cannot
> open?**

The book still provides the essential ingredients: the benchmark, the exact
prompts, the grading code, and honest measurement discipline. This project
ports all of that to Swift and treats the book's Python as the reference
implementation — where the two must differ, the difference is written down in
the [divergence ledger](divergences.md), nearly always with a test that pins
it.

## The techniques

Four techniques from the book's chapters 4 and 5, each explained without
jargon.
All of them are things you do *around* the model — the model itself never
changes.

**Chain of thought.** Append one instruction to the question: *"Explain step
by step."* A language model produces its answer one word at a time and has
nowhere to think except the words it writes — so making it show its work
gives it working space, the difference between doing arithmetic on paper and
in your head.

**Self-consistency.** Ask the same question *k* times (say, five) with the
dice turned on, then have the answers vote. Individual mistakes tend to
scatter in different directions; the right answer tends to recur. Ties can
either count as "no answer" or go to the earliest answer, and the run can
stop early once one answer has a majority that later samples can't overturn.
Costs roughly *k* times the time and battery of asking once.

**Best-of-N and the heuristic score.** Generate several candidate answers
and keep the one that *looks* best — judged by a deliberately crude scoring
rule from the book that never checks the math: at comparable lengths, a
properly boxed final answer beats a bare number, a bare number beats rambling
prose, and shorter beats longer within a tier. Cheap, and surprisingly useful
as a filter. (The book
also has a second, smarter scorer based on the model's own confidence — it
needs the per-token probabilities Apple hides, so requesting it here throws
an error instead of quietly substituting something weaker. That refusal is
deliberate; see [honesty rules](#the-honesty-rules).)

**Self-refinement.** Show the model its own answer, ask it what's wrong,
then ask it to rewrite using that critique. The rewrite is kept only if its
heuristic score doesn't drop. The model is marking its own homework — whether
that nets out positive is exactly what a run measures.

## How answers are graded

Grading a math answer sounds trivial and isn't. The model might say the
answer is `14/3`, or `\frac{14}{3}`, or `28/6`, or "about 4.67" — the first
three are the same number and the last one isn't. The grader:

1. **Extracts** the final answer — the last `\boxed{…}` in the response, or
   the last plain number as a fallback.
2. **Normalizes** it — one canonical spelling for fractions, roots, degrees,
   thousands separators, and a dozen other variations.
3. **Checks mathematical equivalence** — exact arithmetic, so `0.5` equals
   `1/2` and `\sqrt{8}` equals `2\sqrt{2}`, but `0.333` does *not* equal
   `1/3`.

The first two stages are ports of the book's Python; the third replaces the
book's SymPy dependency (a Python symbolic-math library with no Swift
equivalent) with a from-scratch exact-arithmetic evaluator. The proof it all
still grades the same: a recorded corpus of **101 test cases graded by the
book's actual code**, which the Swift grader must match verdict-for-verdict.
It currently matches 101/101, with zero excluded cases. That agreement is
what lets an accuracy number from a phone be compared with a number from the
book.

One more honesty rule: when the model *declines* to answer (safety filters
trigger on some phrasing), that's recorded as **refused** — its own category,
never silently lumped in with "wrong", but still counted against accuracy.
The same goes for errors: a problem that failed to reach the model counts
against the score and is labeled so you can see why.

## The measuring stick

The benchmark is **MATH-500**: 500 competition-style math problems across
five difficulty levels, with known answers — the same set the book uses, and
it ships inside the app. Because a full 500-problem run takes hours on a
phone, there's also **dev25**: a fixed 25-problem subset, five per difficulty
level, chosen deterministically. Most questions — does chain-of-thought help?
does voting with five samples beat three? — are answerable on dev25 in about
a coffee break.

Every experiment is a **two-arm comparison**, run problem by problem:

- **Out of the box** — the book's plain prompt, greedy decoding, one call.
- **Enhanced** — whatever combination of the four techniques you switched
  on.

Both arms are graded by the same code. The difference between their scores
is what the techniques are worth — that's the entire experiment.

A few measurement quirks are deliberate. Speed is reported in **characters
per second**, not the usual tokens per second, because Apple's API keeps
token counts private — the project reports a true number in odd units rather
than an estimated number in familiar ones. And accuracy always counts
refusals and errors against the score: a problem the model wouldn't or
couldn't answer is not a free pass.

## The honesty rules

A project like this lives or dies on not fooling itself, so the discipline
is enforced by code rather than good intentions:

- The package *names* what Apple's API withholds — raw probabilities,
  token access, swappable weights — in a capability table, and a test pins
  that table. Asking for a technique that needs a missing capability
  **throws an error** instead of silently substituting something weaker. If
  Apple ever exposes more, a failing test will announce it.
- Token counts are reported as *nil*, never estimated.
- Reports, baselines, and the run log are append-only — a new run never
  overwrites an old one. (An in-progress comparison run does update its own
  single record as it checkpoints, and the app lets you delete saved runs by
  hand.)
- Every deliberate or forced deviation from the book is recorded in the
  [divergence ledger](divergences.md), nearly always with the test that pins
  the behavior.

## The definition of done

One test in the suite is **deliberately red**. It loads the recorded
out-of-the-box baseline, runs the ladder of techniques over dev25 —
chain-of-thought, self-consistency with five samples, best-of-five,
self-refinement — and asserts that the best of them *strictly beats* the
baseline. Until an enhanced configuration actually wins, the test fails, and
deleting it to make the suite green is against the rules. It is the
project's definition of done, kept where it can't be forgotten: in the test
suite.

## Where to go next

- [Getting started](getting-started.md) — clone, build, and run everything.
- [ReasoningLab](reasoninglab.md) — the iPhone app that runs the experiment.
- [ReasoningKit](reasoningkit.md) — the Swift package and its test suite.
- [The divergence ledger](divergences.md) — every difference from the book.
- [Why runs keep the screen on](background.md) — the iOS process-lifecycle
  story, and how checkpointing makes interruption cheap.

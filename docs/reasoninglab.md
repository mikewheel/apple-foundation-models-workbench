# ReasoningLab — the app that runs the experiment

ReasoningLab (shown on the home screen as **Reasoning Lab**) is a
self-contained iOS 27 iPhone app that turns the project's question into an
experiment you can hold: does inference-time technique measurably improve
Apple's on-device model at math? Everything runs on the phone — the model,
the MATH-500 dataset, even the math typesetting. The app never touches the
network.

## The flow

**1. Pick a dataset.** *Dev 25* (25 problems, five per difficulty level — a
coffee-break run) or *Full MATH-500* (all 500 — hours; keep the phone
plugged in).

**2. Configure the enhanced arm.** The "Enhancements" screen exposes every
knob the book turns and nothing else. Each technique section cites the book
chapter it comes from, and a built-in guide — *What the Knobs Do*, ten short topics
in original plain-English wording — explains every setting for the
technically curious non-expert. The knobs:

| Knob | Options (default) |
|---|---|
| Prompt template | The book's standard "Question:" wrapper, the "Problem:" variant, or no template at all |
| Chain of thought | On/off (on), with the instruction text itself editable — default *"Explain step by step."* |
| Self-consistency | On/off (on); 3–10 answers to collect (5); tie handling — count as no answer, or take the earliest (earliest); stop early once one answer has an unbeatable majority (on) |
| Best-of-N | On/off (off); 2–8 candidates (3). Hidden while self-consistency is on — there, the same switch instead makes the scorer break vote ties |
| Self-refinement | On/off (off); 1–3 critique rounds (1) |
| Randomness | Temperature 0.1–1.5 (0.8) and top-p 0.5–1.0 (0.9) — used only by the multi-sample techniques; sampling seeds are fixed internally so runs stay reproducible |
| Response limit | 256 / 512 / 1024 / 2048 tokens (1024) — set it too low and reasoning gets cut off mid-thought, which simply grades as wrong |

**3. Run.** Every problem is answered twice — once by the model out of the
box (plain template, greedy, one call), once through your enhanced pipeline —
and both are graded on the spot. The run screen is a live worksheet: a score
race between the two arms, progress with an ETA, battery and thermal
readouts, and every problem's status as it happens. A "only where they
disagree" filter jumps straight to the problems where the arms split, which
is where the insight lives. *Stop* finishes the problem in flight and keeps
everything graded so far; *Force stop* bails immediately and keeps everything
except the problem in flight. You can also *Hide* the run screen and let the
run continue while you look around the rest of the app.

**4. Dig in.** A finished run shows both accuracies, the configuration, and
cost telemetry: wall time, model calls, characters per second (tokens are
hidden by Apple's API, so the app reports a true number in odd units),
battery drop, and peak thermal state. Rows filter by *All*, *Arms differ*,
*Enhanced wins*, *Baseline wins*, or *Both wrong*. Tapping a problem opens a
KaTeX-typeset drill-down — the question, the expected answer, both full
responses with the answer the grader extracted from each, and a trace of what
the enhanced pipeline actually did ("self-consistency: 5 samples", "vote
winner: 14/3", "refinement round 1: revision rejected"). KaTeX is bundled
with the app, fonts and all, so the math renders offline.

Verdicts are honest: **correct**, **incorrect**, **refused** (the model
declined to answer), and **error** (the problem never got a usable answer).
Both failing verdicts carry the full record of what went wrong — category,
error domain and code, the framework's own metadata, how many attempts it
took — and a finished run summarises them: what failed, how often, and which
underlying error is most common. [When a run fails](failures.md) covers the
categories and the one that reads most alarmingly and matters least: a safety
classifier that failed to *run* is not the model objecting to your maths.

## Interruptions are cheap by design

iOS won't let an app compute for hours in the background, so a run pauses
the moment you switch away — the full analysis lives in
[Foreground runs & checkpointing](background.md). The app's answer is to
make interruption cost almost nothing:

- The screen stays awake for the whole run (dim it; over hours the display
  can cost more battery than the inference).
- A checkpoint — the complete run so far, every response included — is saved
  every five problems, plus the moment the app leaves the foreground, on
  stop, on error, and on completion. Each checkpoint atomically replaces the
  last, so a run is always one file.
- An interrupted run shows up in *Past runs* with a resume action (and on
  the home screen, for the most recent one). Resume loads what was graded,
  runs only the remainder, and merges the result into the same record — 
  deliberately using the run's **original settings**, not whatever the
  config screen says today, so one run never mixes two experiments.

## Running it

```bash
just lab-sim     # build + launch in the iOS 27 simulator
just lab-flash   # build + install + launch on a connected iPhone
just lab-demo    # simulator, driven by a scripted stand-in model (DEBUG-only)
```

:::{warning}
The simulator reports the model as available and then fails every generation
call — a simulator run completes in seconds with every problem marked
`error`, and the results screen says so when most rows errored. Use
`just lab-demo` to see the live run screen working (a deterministic stand-in
answers slowly, with the baseline arm scoring ~55% and the enhanced arm
~75%, so the race has a story), and a real device for real numbers. See
[Getting started](getting-started.md) for the one-time provisioning step.
:::

## Where results live

Every run — finished, stopped, or interrupted — is one JSON file under the
app's `Application Support/ReasoningKit/Comparisons/`, written atomically
and browsable in the app afterward. A 25-problem run is a few tens of
kilobytes; a full MATH-500 run is on the order of a megabyte, dominated by
the stored response texts. Storage is local to the app container: deleting
the app deletes every run.

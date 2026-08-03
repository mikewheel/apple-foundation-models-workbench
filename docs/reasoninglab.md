# ReasoningLab — the demo app

A self-contained iOS 27 app (iPhone 17 class) that turns the project's
question into an experiment you can hold: **does inference-time technique
measurably improve the on-device model at math?**

## One screen flow

1. **Pick a dataset** — Dev 25 (a coffee-break run) or the full MATH-500
   (hours; keep the phone plugged in).
2. **Configure the enhanced arm** — every knob the book turns and nothing
   else: prompt template variant, editable chain-of-thought wording,
   temperature / top-p / seed, self-consistency k + tie handling + early stop,
   best-of-N, refinement rounds, response cap. Each control cites its book
   section, and a built-in **guide** explains every knob in plain language for
   the technically-curious non-LLM-expert.
3. **Run** — every problem is answered twice: once by the model out of the box
   (plain template, greedy), once by your enhanced pipeline. Live score race,
   progress and ETA, battery/thermal telemetry, and a graceful Stop that keeps
   partial results.
4. **Dig in** — per-problem verdicts with filters ("arms differ" is where the
   insight lives), run-level metrics (wall time, model calls, chars/sec,
   battery drop, peak thermal state), and a KaTeX-typeset drill-down showing
   the question, expected answer, both full responses, and a trace of what the
   pipeline did. Math rendering is bundled KaTeX — fully offline.

## Running it

```bash
just lab-sim     # build + launch in the iOS 27 simulator
just lab-flash   # build + install + launch on a connected iPhone
just lab-demo    # simulator, driven by a scripted stand-in model (DEBUG-only)
```

:::{warning}
The simulator reports the model as available and then fails every generation
call — a simulator run completes in seconds with every problem marked `error`.
Use `just lab-demo` to exercise the run screen, and a real device for real
numbers. See [Getting started](getting-started.md) for the one-time device
provisioning step.
:::

## Long runs, interruptions, resume

A run needs the app in the foreground with the screen on; the app disables the
idle timer, checkpoints the full run state every five problems (and on
backgrounding, stop, error, and completion), and offers resume for anything
interrupted. Resume deliberately reuses the run's **original configuration**,
not whatever the settings screen currently says, so one file never mixes two
experiments. The full analysis — SDK evidence for why background runs are
impossible, checkpoint mechanics, and ten plainly-stated limitations — is in
[Foreground runs & checkpointing](background.md).

## Where results live

Every run — finished, stopped, or interrupted — is one JSON file under the
app's `Application Support/ReasoningKit/Comparisons/`, written atomically, and
browsable in the app afterward. A 25-problem run is ~25 KB; a full MATH-500
run is ~500 KB. Storage is local to the app container: deleting the app
deletes every run.

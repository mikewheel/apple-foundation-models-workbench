# Getting started

## What you need

- **Xcode 27 beta** (iOS 27 SDK) for both apps — the `just` recipes default
  `DEVELOPER_DIR` to `/Applications/Xcode-beta.app`. To point elsewhere,
  export `DEVELOPER_DIR` yourself (works for every recipe), or set
  `POCKETLLM_XCODE=<path>` for the recipes that go through the shell helpers
  (`flash`, `sim`, `test`, `lab-flash`). The ReasoningKit package alone
  builds and unit-tests with stock Xcode (`swift test`).
- **Apple-Intelligence-capable hardware** (A17 Pro / M-series, with Apple
  Intelligence enabled) for real generation. Both apps degrade to a clear
  explanatory banner without it.
- [`just`](https://github.com/casey/just) for the recipes —
  `brew install just`.
- **Python 3.11+ with sympy**, only if you regenerate the grader-parity
  corpus or the bundled datasets — see [Python tools](python-tools.md).

## Clone and take stock

```bash
git clone git@github.com:mikewheel/apple-foundation-models-workbench.git
cd apple-foundation-models-workbench
just            # lists every recipe
```

## The five-minute tour

Run the pure-Swift test suite — no device, no model, any Mac:

```bash
just kit-test
```

That's 72 tests in 9 suites; the ones that need a device or hours of
inference skip with a message saying exactly what they'd need.

Launch the flagship app in the simulator:

```bash
just lab-sim
```

:::{warning}
**The iOS simulator cannot run the model.** It reports the model as
*available* and then fails every generation call, so a simulator run of
ReasoningLab finishes in seconds with every problem marked `error` and a 0%
score. That's the app degrading honestly — errors are their own verdict, the
run still completes and saves — but real numbers need a real device. To
exercise the UI without a model, `just lab-demo` runs against a scripted
stand-in (DEBUG builds only; it compiles out of Release).
:::

Put it on your phone:

```bash
just lab-flash
```

:::{note}
**First device install:** provisioning a new bundle ID from the command line
needs Xcode to mint a signing profile once. Open
`ReasoningLab/ReasoningLab.xcodeproj` in the Xcode 27 beta, confirm the
signing team, and Run to your phone one time; `just lab-flash` works
headlessly after that. If device auto-detection misfires, set
`POCKETLLM_DEVICE=<udid>` (`xcrun devicectl list devices`).
:::

## Recipe reference

| Recipe | What it does |
|---|---|
| `just kit-test` | ReasoningKit's UnitOnly plan — pure Swift, runs anywhere |
| `just kit-test-full` | Everything except heavy evals (device tests skip cleanly without Apple Intelligence) |
| `just kit-test-heavy` | Adds the dev25 eval sweeps, baselines, and the milestone test — overnight-class, plugged in (full MATH-500 runs happen in the ReasoningLab app, not the test suite) |
| `just lab-sim` | ReasoningLab in the iOS 27 simulator |
| `just lab-demo` | ReasoningLab in the simulator, driven by a scripted stand-in model |
| `just lab-flash` | ReasoningLab on a connected iPhone |
| `just sim` / `just flash` | The same pair for PocketLLM |
| `just test` | PocketLLM's unit tests in the simulator |
| `just docs` / `just docs-serve` | Build (and serve) this documentation site |

## Before a long run

A full MATH-500 comparison is hours of sustained inference, and iOS has no
background mode that fits it: the run needs the app **open and the screen
on**. The app keeps the screen awake, saves a checkpoint every five problems
(and whenever you switch away), and can resume an interrupted run. Read
[why, and what the checkpoints guarantee](background.md) before committing an
evening — the short version: plug the phone in, turn the brightness down,
leave it on the run screen.

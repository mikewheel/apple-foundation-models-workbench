# Getting started

## What you need

- **Xcode 27 beta** (iOS 27 SDK) for both apps — the `just` recipes default
  `DEVELOPER_DIR` to `/Applications/Xcode-beta.app`; override with
  `POCKETLLM_XCODE=<path>` or by exporting `DEVELOPER_DIR` yourself. The
  ReasoningKit package itself builds and unit-tests with stock Xcode 26
  (`swift test`).
- **Apple-Intelligence-capable hardware** (A17 Pro / M-series, Apple
  Intelligence enabled) for real generation. Both apps degrade to a clear
  banner without it.
- [`just`](https://github.com/casey/just) for the recipes — `brew install just`.
- **Python 3.11+ with sympy**, only if you regenerate the verifier corpus or
  the bundled datasets — see [Python tools](python-tools.md).

## Clone and take stock

```bash
git clone git@github.com:mikewheel/apple-foundation-models-workbench.git
cd apple-foundation-models-workbench
just            # lists every recipe
```

## The five-minute tour

Run the pure-Swift test suite (no device, no model, any Mac):

```bash
just kit-test
```

Launch the flagship demo app in the simulator:

```bash
just lab-sim
```

:::{warning}
**The iOS Simulator cannot actually run the model.** It reports the model as
*available* and then fails every generation call, so a simulator run of
ReasoningLab finishes in seconds with every problem marked `error` and a 0%
score. That's the honest-degradation path working — errors are their own
verdict — but real experiments need a device. To exercise the UI without a
model, `just lab-demo` runs against a scripted stand-in (DEBUG-only; it
compiles out of Release builds).
:::

Put it on your phone:

```bash
just lab-flash
```

:::{note}
**First device install:** provisioning a new bundle ID from the command line
needs Xcode to mint a profile once. Open `ReasoningLab/ReasoningLab.xcodeproj`
in the Xcode 27 beta, confirm the signing team, and Run to your phone one
time; `just lab-flash` works headlessly after that. If device auto-detection
misfires, set `POCKETLLM_DEVICE=<udid>` (`xcrun devicectl list devices`).
:::

## Recipe reference

| Recipe | What it does |
|---|---|
| `just kit-test` | ReasoningKit UnitOnly plan — pure Swift, runs anywhere |
| `just kit-test-full` | + device tests (skip cleanly without Apple Intelligence) |
| `just kit-test-heavy` | + dev25/MATH-500 evals and the milestone test (overnight-class) |
| `just lab-sim` | Build + launch ReasoningLab in the iOS 27 simulator |
| `just lab-demo` | ReasoningLab in the simulator against a scripted stand-in model |
| `just lab-flash` | Build + install + launch ReasoningLab on a connected iPhone |
| `just sim` / `just flash` | Same pair for PocketLLM |
| `just test` | PocketLLM unit tests in the simulator |
| `just docs` / `just docs-serve` | Build (and serve) this documentation site |

## Before a long run

A full MATH-500 comparison is hours of sustained inference, and iOS has no
background mode that fits it: the run needs the app **open and the screen
on**. The app keeps the screen awake, checkpoints as it goes, and can resume
an interrupted run. Read [why, and what the checkpoints
guarantee](background.md) before committing an evening to a run — the short
version is: plug the phone in, turn the brightness down, leave it on the run
screen.

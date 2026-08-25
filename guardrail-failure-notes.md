# Investigation notes: `SensitiveContentAnalysisML error 15`

Working notes from diagnosing the errors in the MATH-500 re-run on an iPhone 17
Pro / iOS 27.0, August 2026.

For the settled version — what the failure is, what the harness now does about
it, and how to read it in the app — see [docs/failures.md](docs/failures.md).
This file is the other half: how it was worked out, what the evidence actually
was, what didn't work, and where the first attempt at a fix was wrong.

---

## The short version

`com.apple.SensitiveContentAnalysisML error 15` is **not the safety guardrail
objecting to your content**. It is the guardrail *failing to start*. It arrives
in bursts lasting tens of seconds, clears on its own, and has nothing to do
with the questions being asked.

It reached your run as an anonymous `.error` row because it is not any case of
`LanguageModelError` — Foundation Models leaks the subsystem's raw `NSError`
straight through `session.respond`, and it carries no localized description, so
`localizedDescription` produced the same useless sentence every time.

---

## The symptom

Rows in the run said this, and nothing else:

```
The operation couldn't be completed.
(com.apple.SensitiveContentAnalysisML error 15.)
```

Alarming on a dataset of five hundred high-school and undergraduate maths
problems. The obvious reading — Apple's guardrail is refusing your questions —
turned out to be wrong, and the run itself contained the disproof.

## The evidence

Pulled the partial run off the phone:

```bash
xcrun devicectl device info files --device <udid> \
  --domain-type appDataContainer --domain-identifier dev.mbw.ReasoningLab

xcrun devicectl device copy from --device <udid> \
  --domain-type appDataContainer --domain-identifier dev.mbw.ReasoningLab \
  --source "Library/Application Support/ReasoningKit/Comparisons/<uuid>.json" \
  --destination ./device_run.json
```

What it contained:

| | |
|---|---|
| Dataset | MATH-500, 41 of 500 problems graded, interrupted |
| Config | CoT + self-consistency k=5 + refinement, 2048 max tokens |
| Model calls | 223 |
| Wall time | 3,268 s |
| Peak thermal state | `fair` |
| Battery | 90% → 100% (charging, as expected) |
| **Failed arms** | **21 of 82 (25.6%)** — 11 baseline, 10 enhanced |
| Of those | **20 × `SensitiveContentAnalysisML error 15`**, 1 × bare `LanguageModelError -1` |

Then the part that settled it — laying the rows out in order:

| Rows | Outcome | Time per failed arm |
|---|---|---|
| 0–4 | fine | — |
| **5–13** | every arm failed | **0.0–0.1 s** |
| 14–18 | fine | — |
| **19–20** | every arm failed | **0.0–0.1 s** |
| 21–40 | fine | — |

Two things follow immediately:

1. **The failures are bursty, not scattered.** Nine consecutive problems, then
   five clean ones, then two more, then twenty clean ones. A per-prompt content
   judgement would not cluster like that — the problems in rows 5–13 have
   nothing in common with each other that rows 14–18 lack.
2. **Every failed call returned in under a tenth of a second.** A working call
   to this model takes seconds to tens of seconds. A content check that ran and
   reached a verdict cannot come back that fast. The classifier was not
   deciding; it was not executing.

Both bursts ended without intervention.

## What error 15 actually is

The guardrail is not a keyword filter. From the symbol table of the private
`SensitiveContentAnalysisML` framework in the dyld shared cache:

```
_TtC26SensitiveContentAnalysisML19SCMLSafetyGuardrail
_TtC26SensitiveContentAnalysisML25SCMLSafetyGuardrailResult
_TtC26SensitiveContentAnalysisML12AFMModelCore
_TtC26SensitiveContentAnalysisML8AFMModel
_TtC26SensitiveContentAnalysisML24CoherentAssetLockWrapper
_TtC26SensitiveContentAnalysisML25StandaloneBinarySemaphore
```

Plus, from `GenerativeModels` (the Foundation Models internals):

```
_TtC16GenerativeModels37SensitiveContentSettingsCachableModel
```

So: the safety check is **a second model of its own**, sitting behind an asset
lock and a binary semaphore, and Foundation Models runs it on every generation.
That is a lot of machinery to bring up, and machinery that can fail to come up.

Found with:

```bash
cd /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/
strings -a dyld_shared_cache_arm64e.03.dyldreadonly | grep SensitiveContentAnalysisML
```

### Why it escapes the framework's error handling

The iOS 27 SDK declares exactly nine `LanguageModelError` cases:

`contextSizeExceeded`, `rateLimited`, `guardrailViolation`, `refusal`,
`unsupportedCapability`, `unsupportedTranscriptContent`,
`unsupportedGenerationGuide`, `unsupportedLanguageOrLocale`, `timeout`.

This is none of them. When the classifier fails to run, the subsystem's own
`NSError` comes straight up through `session.respond` untranslated. Our backend
only recognised three cases, so it fell through the `default:` branch untouched
and landed as a nameless `.error`.

Read the case list yourself at:

```
/Applications/Xcode-beta.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/
  iPhoneOS27.0.sdk/System/Library/Frameworks/FoundationModels.framework/
  Modules/FoundationModels.swiftmodule/arm64e-apple-ios.swiftinterface
```

Worth knowing while you're in there: **every one of those nine cases carries a
`metadata: [String: any Sendable]` dictionary and a `debugDescription`.** We
were discarding both entirely and recording `localizedDescription` instead,
which is the least informative string available.

### The confirming reproduction

The iOS Simulator reproduces it **100% of the time**. It reports the model as
available and then fails every call — and the failure it produces is precisely
`com.apple.SensitiveContentAnalysisML error 15`, nested underneath a
`FoundationModels.LanguageModelError -1`:

```json
{
  "category": "guardrailUnavailable",
  "message": "the on-device safety check failed to run
              (com.apple.SensitiveContentAnalysisML 15) — surfaced beneath
              FoundationModels.LanguageModelError -1: The operation couldn't
              be completed. (com.apple.SensitiveContentAnalysisML error 15.)",
  "metadata": { "guardrailSubsystem": "com.apple.SensitiveContentAnalysisML#15" }
}
```

The simulator has no model assets at all. That is the whole tell: **error 15
means the safety classifier is unavailable.** Permanently in the simulator;
intermittently on a device under sustained load.

Note it arrives *nested*, which is why the detection walks the entire
`NSError` chain rather than checking the top level.

---

## What didn't work

Recording the negative results, because they were most of the time spent.

**The Mac could not reproduce it.** macOS 26.5.2, Apple Intelligence active. I
wrote two probes against the real model:

| Probe | Load shape | Result |
|---|---|---|
| Sequential MATH-500 prompts | 25 problems, fresh session each, ~18.9 s/problem | **25/25 succeeded** |
| Rapid session churn | 60 short calls, 4-way concurrency, 0.40 calls/s | **60/60 succeeded**, thermal nominal |

So the fault did not appear on a thermally-unconstrained Mac on macOS 26 at
either low or high session-churn rates. That is consistent with it being
specific to iOS 27 and/or to a thermally-loaded phone, but it is not proof of
either — it is an absence of evidence, and it means the *cause* was never
directly observed, only the effect.

**The device was healthy when I tested it.** A dev25 run on your phone with the
instrumented build: 26 rows, 52 model calls, **zero failures**, 223 s, thermal
nominal. So the recovery path is reasoned from your run's data and verified
against the simulator's 100% reproduction — but it has not yet been seen
working against the real intermittent fault in the wild. Your next MATH-500 run
is the actual test.

**`log stream --device` no longer exists** on current macOS, so Apple's own
os_log messages from the device were not available. The run JSON was the
evidence instead.

---

## The fix, and the wrong first version

This is the part worth remembering.

### Attempt 1: retry + circuit breaker — wrong

The first cut retried transient failures and added a circuit breaker: after
**3 consecutive give-ups**, stop retrying for the rest of the run. The
reasoning was to protect against a permanently-dead model, where retrying every
call multiplies a doomed run's duration by four.

Running it against the simulator proved the breaker worked for *that* case —
wall time dropped from 12+ minutes back to 15 seconds.

But it is exactly backwards for your case. Your outage spans nine consecutive
problems. The breaker latches after three give-ups, which is **mid-burst**, and
then fast-fails every remaining problem in the outage — the precise problems it
was supposed to save.

### Attempt 2: retry + run-level pacing — what shipped

The insight the burst table forces: because each failure is *instantaneous*, a
run left to itself sprints through nine problems' worth of calls inside a
single outage. Per-call retries add seconds against something lasting tens of
seconds. The right lever isn't per-call at all — it's the pace of the run.

So, two mechanisms:

- **Per-call retries**, short backoff (0.5 s doubling). Deliberately shorter
  than the rate-limit backoff, which stays at 2 s doubling. A throttle is the
  system asking you to slow down and the wait has to mean something; waiting
  eight seconds does not make a classifier more likely to load. On a
  500-problem run at six calls a problem, that difference is hours of pure
  sleeping.
- **Run-level pacing.** Once a fault streak says an outage is underway (4
  consecutive faults ≈ 2 problems), the run **pauses 10 seconds between
  problems**. This is the part that actually saves problems: it walks the run
  through the outage instead of feeding every remaining problem into it.

Both stop after **16 consecutive faults with no success at all** (≈ 8 problems)
— past that, no plausible outage is still being waited out, and a run against a
model that genuinely isn't there should finish in a couple of minutes rather
than hours. Any success releases everything. Only *transient* faults count, so
a run losing every problem to refusals is not paced as an outage.

The trade-off is real and unavoidable: you cannot simultaneously fail fast on a
dead model and be patient with a long outage, because for the first several
calls they are indistinguishable. This errs toward patience, because on this
project losing problems is the expensive failure.

---

## What gets recorded now

Every failed generation produces a `RunFailure`:

- an aggregatable **category** (see the table in docs/failures.md)
- the real **NSError domain and code**, plus a `causeSignature` that names the
  *underlying* cause rather than our own wrapper — otherwise every distinct
  guardrail fault collapses onto one line
- Foundation Models' **`metadata` dictionary** (previously discarded)
- the **underlying-error chain**
- **attempt count** and **thermal state** at the moment of failure

Plus, at run level: **recovered failures** — ones a retry rode out. Those are
the ones that would otherwise vanish completely, since the row and the score
both look perfect afterwards. A rising recovered count is the warning that
arrives *before* the numbers start moving.

One record per generation call, never one per attempt — counting attempts would
inflate every rate the telemetry exists to measure.

### In the app

- **Failures** section on a finished run: rows lost vs. retried away, share of
  model calls that hit a failure, breakdown by category, and a tally by
  underlying `domain#code` — the one that answers "what is going wrong most
  often"
- A **Failed** row filter
- Full per-problem record behind a toolbar button on the problem detail screen
- If the run paused to wait out an outage, it says so and how many times

The "most problems failed" banner used to blame the simulator unconditionally;
it now names the actual dominant cause, so a device run spoiled by a broken
safety check is no longer told to try a real device it is already running on.

---

## Still open

- **Whether it can be prevented rather than survived.** Every generation opens
  a fresh `LanguageModelSession` — on a 500-problem run with self-consistency
  that's several thousand sessions. If the guardrail is re-armed per session,
  that churn is a plausible trigger. But sessions can't be reused across
  independent eval prompts without transcripts bleeding into each other, so
  this is a constraint, not a fix waiting to be applied. (`prewarm(promptPrefix:)`
  exists on `LanguageModelSession` and might be worth a try.)
- **`SystemLanguageModel(guardrails: .permissiveContentTransformations)` is
  untested.** It exists and is the obvious thing to try. I could not A/B it,
  because the device stayed healthy through every attempt to provoke the fault,
  and an untested workaround is not a finding. The mechanism argues against it
  — a permissive setting most likely changes the classifier's *thresholds*, not
  whether it *loads* — but that's reasoning, not evidence.
- **`LanguageModelError -1`.** One failure in your run was a bare framework
  error with no subsystem underneath. It's now captured with its domain and
  code rather than flattened, which is all that can honestly be said about a
  single instance. It is currently classified `.unknown` and not retried.

---

## Checking your next run

The instrumented Release build is already on the phone. After the next
MATH-500 run, open it and look at the **Failures** section. What to read:

- **"N failed rows, plus M recovered by retry"** — M is the number the old
  build would have lost silently. If M is large and N is small, the fix is
  working.
- **The `domain#code` tally** — `com.apple.SensitiveContentAnalysisML#15`
  should dominate if this recurs.
- **"Paused K times to wait out a burst of failures"** — real time spent doing
  nothing. It inflates wall time, and a high K means the device was struggling
  even if the score came out clean.

To pull the raw run off the phone for analysis, use the `devicectl` commands at
the top of this file.

---

## Reference

- Settled documentation: [docs/failures.md](docs/failures.md)
- Implementation: `ReasoningKit/Sources/ReasoningKit/Metrics/RunFailure.swift`,
  `Metrics/FailureLog.swift`, `Backends/AppleFMBackend.swift`,
  `Backends/FoundationModelsBridge.swift`
- Tests: `ReasoningKit/Tests/ReasoningKitTests/FailureTelemetryTests.swift`
  (28 new tests; suite went from 72 to 100)
- Field fixture: `ReasoningKit/Tests/ReasoningKitTests/Fixtures/spoiled_math500_run.json`
  — three rows from your actual run, pinning that pre-telemetry runs still
  decode. `ComparisonStore.loadAll` drops anything that throws, so a decode
  regression would have silently deleted your partial runs from the shelf.
- Commits: `git log main..feat/track_error_messages_better`

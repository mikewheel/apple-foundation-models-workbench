# When a run fails

A run that ends at 43% has two possible stories behind it. The model got 43%
of the problems right, or the model got most of them right and the phone
stopped answering for a while. Those mean opposite things, and until recently
this project could not tell them apart.

This page is about the second story: what goes wrong on a long unattended
batch, how the harness records it, and what it does about it.

## The failure that prompted all this

A MATH-500 run on an iPhone 17 Pro running iOS 27.0 was losing about a quarter
of its answers. The rows that failed said this, and only this:

```
The operation couldn't be completed.
(com.apple.SensitiveContentAnalysisML error 15.)
```

Which is alarming, because MATH-500 is five hundred high-school and
undergraduate maths problems. Nothing in it is sensitive. The obvious reading
— that Apple's safety guardrail was objecting to the questions — was wrong,
and the run itself contained the proof.

### What the run actually showed

Pulling the partial run off the phone and laying the rows out in order:

| Rows | Outcome | Time per failed arm |
|---|---|---|
| 0–4 | fine | — |
| **5–13** | **every arm failed** | 0.0–0.1 s |
| 14–18 | fine | — |
| **19–20** | **every arm failed** | 0.0–0.1 s |
| 21–40 | fine | — |

Two things stand out. The failures come in **bursts** rather than scattered
across the run, and each failed call returned in **under a tenth of a
second**. A working call to this model takes seconds to tens of seconds. A
content check that ran and reached a verdict cannot come back that fast.

So the classifier was not judging the questions. It was not running at all.
Both bursts cleared on their own, with no intervention.

### What error 15 is

Apple's on-device safety guardrail is not a small piece of string matching. It
lives in the private `SensitiveContentAnalysisML` framework, whose symbol
table names an `SCMLSafetyGuardrail`, an `SCMLSafetyGuardrailResult`, an
`AFMModel` and `AFMModelCore` of its own, a `CoherentAssetLockWrapper` and a
`StandaloneBinarySemaphore`. It is a second model, behind an asset lock and a
concurrency gate, and Foundation Models runs it on every generation.

When that machinery fails to come up, the framework leaks the subsystem's own
`NSError` straight through `session.respond`. It is not any case of
`LanguageModelError` — the SDK declares nine, and this is none of them, so
nothing translates it and nothing catches it. It carries no localized
description either, which is why `localizedDescription` produced the generic
sentence above.

The iOS Simulator makes this easy to confirm: it reports the model as
available and then fails *every* call, and the failure it produces is exactly
`com.apple.SensitiveContentAnalysisML error 15`, nested underneath a
`FoundationModels.LanguageModelError`. The simulator has no model assets at
all. Error 15 is the safety classifier being unavailable.

On a device it is intermittent instead of permanent — a transient outage under
sustained load, lasting tens of seconds and then clearing.

:::{note}
This is inference from Apple's shipped binaries and from the behaviour of real
runs, not documented API. Error 15 has no public meaning. What is *certain* is
the shape: the failures are instantaneous, they arrive in bursts, they clear
on their own, and they are not a verdict about the content.
:::

## What the harness does about it

### It names the failure

`.guardrailUnavailable` is its own category, deliberately separate from
`.refused`. A refusal is the model declining — a fact about the prompt, and a
legitimate result worth recording. A classifier that failed to start is a fact
about the device. Folding the second into the first would turn an
infrastructure fault into a claim that a maths question was unsafe.

The detection walks the whole `NSError` chain, because the subsystem's error
usually arrives wrapped.

### It retries, and it waits

The failure is transient, so retrying it is worth something. But per-call
retries add seconds and these outages last tens of them, so retrying alone is
not enough — and because each call fails *instantly*, a run left to itself
sprints through nine problems' worth of calls inside a single outage.

So there are two mechanisms:

- **Per-call retries** with a short backoff (0.5 s, doubling). Deliberately
  shorter than the rate-limit backoff: a throttle is the system asking you to
  slow down, while waiting eight seconds does not make a classifier more
  likely to load.
- **Run-level pacing.** Once a streak of failures says an outage is underway,
  the run pauses ten seconds between problems. This is the part that actually
  saves problems: it walks the run through the outage instead of feeding
  every remaining problem into it.

Both stop after sixteen consecutive failures with no success in between. Past
that point no plausible outage is still being waited out, and the alternative
is a run against a model that is not there taking hours to discover it. Any
success releases everything.

### It records what happened

Every failed generation now produces a `RunFailure`: a category, the real
`NSError` domain and code, Foundation Models' own `metadata` dictionary (which
was previously discarded entirely), the underlying-error chain, the attempt
count, and the thermal state at the moment it happened.

Failures that a retry recovered from are recorded too. Those are the ones that
would otherwise vanish completely — the row is fine, the score is fine, and
the only evidence that the device is struggling is gone by the time anyone
looks. A rising count of recovered failures is the warning that arrives before
the numbers start moving.

## Reading it in the app

A finished run has a **Failures** section: how many rows were lost and how
many were retried away, the share of model calls that hit a failure, a
breakdown by category, and a tally by underlying `domain#code` — which is the
one that answers "what is going wrong most often". A **Failed** filter puts
the affected problems one tap away, and each problem's detail screen carries
the full record behind a toolbar button.

If the run paused to wait out an outage, it says so and how many times. That
is real time the run spent doing nothing, and a run that paused a lot met a
struggling device even if it ended up scoring cleanly.

## The categories

| Category | Meaning | Retried |
|---|---|---|
| `refused` | The model declined. Its answer, not a fault. | no |
| `rateLimited` | Throttled, and the bounded retries did not outlast it. | yes (long backoff) |
| `contextOverflow` | Prompt plus response cap exceeded the window. Our configuration. | no |
| `timeout` | The framework gave up waiting on the model. | yes |
| `guardrailUnavailable` | The safety classifier failed to run. | yes |
| `unsupported` | The request asked for something the model does not support. | no |
| `backendUnavailable` | No usable backend on this device. | no |
| `grading` | Our own verifier threw. Not the model's failure. | no |
| `cancelled` | The run was stopped. | no |
| `unknown` | Not yet classified. A category that grows is a bug report. | no |

## What is still open

- **Whether it can be prevented rather than survived.** Every generation here
  opens a fresh `LanguageModelSession`, which on a 500-problem run with
  self-consistency is several thousand sessions. If the guardrail is re-armed
  per session, that churn is a plausible trigger — but sessions cannot be
  reused across independent eval prompts without their transcripts bleeding
  into each other, so this is a constraint rather than a fix in waiting.
- **Whether `SystemLanguageModel(guardrails: .permissiveContentTransformations)`
  helps.** It exists, and it is the obvious thing to try. It is untested here:
  the fault is intermittent, the device was healthy through every attempt to
  provoke it, and a workaround that has not been measured is not a finding.
  The mechanism argues against it — a permissive setting most likely changes
  the classifier's thresholds, not whether it loads — but that is reasoning,
  not evidence.
- **`LanguageModelError -1`.** One failure in the original run was a bare
  framework error with no subsystem underneath. It is now captured with its
  domain and code rather than flattened, which is all that can honestly be
  said about a single instance.

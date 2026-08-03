# Why a run needs the app open — and what we do about it

A full MATH-500 comparison is roughly 500 problems × two arms × however many
model calls your enhancements ask for. On a phone that is hours. The obvious
question is why it can't just run in the background while you get on with your
life, and the answer is specific enough to be worth writing down.

Short version: **the model isn't the obstacle — the process lifecycle is.**
Apple's Foundation Models framework appears willing to generate in the
background. iOS is not willing to keep an app running long enough for it to
matter. So Reasoning Lab runs in the foreground with the screen awake, and
invests instead in making interruption cheap.

Everything below was verified against the iOS 27 SDK in Xcode 27 beta
(`27A5218g`) rather than recalled, with file paths given so you can check it.

---

## 1. Foundation Models does not forbid background inference

`FoundationModels.framework` ships no headers — only a Swift module — and its
`.swiftinterface` contains **zero doc comments**; the prose lives in the binary
`.swiftdoc`. Across both files the word "background" appears in exactly five
places, and three of them are about us:

- On every `streamResponse` overload (18 of them):

  > *"If running in the background, use the non-streaming
  > `respond(to:options:)` method to reduce the likelihood of encountering
  > `rateLimited` errors."*

- On the (now deprecated) `GenerationError.rateLimited`:

  > *"This error will only happen if your app is running in the background and
  > exceeds the system defined rate limit."*

- On `prewarm(promptPrefix:)`:

  > *"Calling this method does not guarantee that the system loads your assets
  > immediately, particularly if your app is running in the background or the
  > system is under load."*

Read together, these only make sense if background inference *runs*. The
framework doesn't reject it; it throttles it and tells you to prefer
non-streaming requests there. (We already use `respond(to:options:)`, not
streaming, for every eval request.)

Just as telling is what the SDK **never** says. Searching both files for
`foreground`, `suspend`, `suspended`, `applicationState`, `scenePhase`,
`beginBackgroundTask`, `BGTask`, and `expiring` returns nothing, and the only
matches for `terminate` are two notes about a *response* being terminated
early at the token cap — nothing about the process.
There is no error case for "your app was suspended mid-generation," no
documented behaviour for it, and no API to request background eligibility or
priority. The framework is simply silent on process lifecycle — it assumes
somebody else is keeping you alive.

There is also no declared limit on how many sessions you may hold, and only one
concurrency rule, on `LanguageModelSession.Error`:

> *"A language model session only supports one request at a time."*

(We create a fresh session per request, so this never binds.)

**Note on Core AI.** An earlier version of this project had a second track that
ran an open-weights Qwen3-0.6B through Apple's Core AI framework; that track
was deliberately scoped out (see the
[divergence ledger](divergences.md), D-000) and no Core AI code remains. It
wouldn't have changed this analysis: the limitation below is imposed by the
operating system on *any* app doing sustained computation, not by whichever
inference framework does the computing.

## 2. iOS will not keep the app running

`UIBackgroundModes` is a fixed, enumerated list, and no entry covers "keep
computing." Most of them (audio, location, VoIP, Bluetooth, external accessory)
require your app to genuinely be doing that thing; using one as a keep-alive is
both dishonest and a well-known route to App Store rejection. Neither app in
this repo declares any background mode.

The one candidate worth taking seriously is the `processing` mode, backed by
`BGProcessingTaskRequest`. Its own header
(`.../iPhoneOS.sdk/System/Library/Frameworks/BackgroundTasks.framework/Headers/BGTaskRequest.h`)
rules out this use case in its opening sentences:

> *"A request to launch your app in the background to execute a processing task
> that can take **minutes** to complete."*
>
> *"Schedule a processing task request to ask that the system launch your app
> when conditions are favorable for battery life to handle deferrable,
> longer-running processing, such as syncing, database maintenance, or similar
> tasks. The system will attempt to fulfill this request to the best of its
> ability **within the next two days** as long as the user has used your app
> within the past week."*

That is a contract for deferrable maintenance, scheduled at the system's
discretion, measured in minutes. Our workload is the opposite on every axis: it
is hours long, the user just asked for it, and they want to watch it. Even
`earliestBeginDate` only promises a task *won't start before* a given date —
never that it starts at all. `BGAppRefreshTaskRequest` is explicitly "a short
refresh task," which is less applicable still.

The remaining tool is `beginBackgroundTask(expirationHandler:)`, which buys a
short grace period measured in tens of seconds. That is enough to *finish* a
piece of work — flushing a file, closing a connection — and nowhere near enough
to *continue* one.

And even if you engineered around all of that, point 1 says background
inference is explicitly rate-limited. A 500-problem batch is exactly the shape
of workload that would trip it.

**Conclusion:** the run stays in the foreground. `AppModel` disables the idle
timer for the duration (`UIApplication.shared.isIdleTimerDisabled`), so the
screen stays lit and the phone won't auto-lock on its own — plug in, leave it on
the run screen, walk away. What you can't do is switch to another app or press
the power button. Turning the brightness down is worth it: over a multi-hour run
the display plausibly costs more energy than the inference does, and the run's
own battery telemetry will show you.

---

## 3. The workaround: checkpointing

Since interruption can't be prevented, it's made cheap. A run is written to disk
as it goes, and an interrupted run can be resumed rather than restarted.

### Mechanics

**Identity.** A run is assigned a `UUID` when it starts. Every checkpoint writes
to `Application Support/ReasoningKit/Comparisons/<uuid>.json` — the *same* path
each time — so checkpoints replace one another instead of accumulating, and the
final record replaces the last checkpoint. One run, one file, start to finish.

**Triggers.** A checkpoint is written:

| When | Where |
|---|---|
| Every 5 completed problems | `AppModel.checkpointIfNeeded()` (`checkpointEvery = 5`) |
| The app leaves the foreground (`scenePhase != .active`) | `ReasoningLabApp` → `AppModel.handleLeavingForeground()` |
| Force stop | `AppModel.forceStopRun()` |
| The run throws | the engine loop's `catch` |
| Normal completion | the `.finished` event, which writes the final, non-interrupted record |

**Contents.** The whole run so far: the configuration used, every graded row
(both arms' full response texts, verdicts, extracted answers, latencies, and
per-problem model-call counts), the aggregate metrics, and an `interrupted`
flag. Nothing is summarised away — a checkpoint is a complete, browsable run.

**Durability.** Writes go through `Data.write(to:options: .atomic)`, which
writes to a temporary file and renames. A process killed mid-write cannot
corrupt the previous checkpoint; at worst the newest one doesn't land.

**Resume.** Picking up an interrupted run loads its dataset, subtracts the
problems it already graded, and runs only the remainder, merging back into the
same record. It deliberately reuses the **original configuration**, not whatever
the settings screen currently says — resuming with today's knobs would produce
one file whose rows came from two different experiments. Original start time,
battery baseline, and prior wall time carry across, so the merged metrics
describe the whole experiment rather than the last sitting.

**Cost.** A 25-problem run is a few tens of kilobytes of JSON; a full
MATH-500 run is on the order of a megabyte, dominated by the stored response
texts. Under the default configuration a problem takes roughly a minute, so a
checkpoint lands every ~5 minutes.

### Limitations, plainly

1. **You always lose the problem in flight.** There is no partial-problem
   state — a problem is graded or it isn't. With self-consistency at k=5 that
   can be six model calls thrown away.
2. **A hard kill can cost up to four more.** Between checkpoints, up to four
   completed problems exist only in memory. Backgrounding the app forces a
   checkpoint, so the ordinary case (you switch apps) costs only the in-flight
   problem; an out-of-memory kill or a crash costs up to five.
3. **The leaving-foreground write has no background-task assertion.** If iOS
   suspends the app the instant it deactivates, that last write may not
   complete. The atomic write means the previous checkpoint survives intact, so
   the failure mode is "lost a few more problems," not "corrupted run." Wrapping
   it in `beginBackgroundTask` would close this and is a known, unimplemented
   improvement.
4. **Checkpoints rewrite the entire run.** Cost per write grows with the run, so
   a full MATH-500 does cumulative I/O in the tens of megabytes. Harmless in
   practice, but it is O(n²) work over a run and would need rethinking at 10×
   the dataset.
5. **Wall time on a resumed run is compute time, not elapsed time.** It sums the
   legs and excludes the hours the app was closed — which is the honest number
   for "how long did this take to compute," but it means `wallTime` no longer
   equals `finishedAt − startedAt`.
6. **Battery delta across a resume is close to meaningless.** The baseline is
   taken at the original start; if you charged the phone in between, the drop
   can read as zero or negative (it clamps at zero). Treat battery figures as
   trustworthy only for runs completed in one sitting.
7. **Peak thermal state is sampled per completed problem**, plus once at start.
   A spike that begins and ends between two problems is invisible.
8. **A resumed run can span model versions.** If iOS updates the on-device model
   between legs, rows from before and after are pooled into one accuracy figure
   with nothing recording the change. Nothing in the API exposes a model
   version to check.
9. **Storage is local to the app container.** Deleting the app deletes every
   run. There is no export, sync, or backup path yet.
10. **A deliberately stopped run and an interrupted one are indistinguishable**
    on disk — both are `interrupted: true`. Resume treats them identically,
    which is intended, but it means "stopped because I'd seen enough" and
    "stopped because the phone rang" look the same later.

---

## 4. If this needs to change

Two directions, in order of how much they'd actually buy:

- **Accept the foreground constraint and shorten the runs.** `dev25` exists for
  this reason: 25 problems, stratified across all five difficulty levels, in a
  coffee break. Most experiments — does chain-of-thought help, does k=5 beat
  k=3 — are answerable there, and full MATH-500 becomes a confirmation run you
  do once, overnight, plugged in.
- **Chunk a long run deliberately.** Resume already supports stopping and
  continuing at will, so a 500-problem run can legitimately be done as several
  sittings. The metrics merge; only the wall-clock and battery caveats above
  apply.

What is *not* worth doing is reaching for `audio` or `location` background modes
to keep the process alive. It would work, and it would be a lie told to the
operating system about what the app is doing.

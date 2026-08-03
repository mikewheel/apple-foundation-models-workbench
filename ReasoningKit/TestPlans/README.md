# Test plans

Two plans, enforced at *runtime* by `TestEnvironment` (environment
variables), so `swift test` on the CLI behaves identically to Xcode:

| Plan | Runs | Selects via |
|---|---|---|
| `UnitOnly` | `.unit` tests only — everything else skips cleanly | `REASONINGKIT_TESTPLAN=UnitOnly` |
| `DeviceFull` | everything except `.heavy`; `.device`/`.parity` tests skip with an explanatory message when Apple Intelligence or a fixture is absent | default (unset) or `REASONINGKIT_TESTPLAN=DeviceFull` |

`.heavy` tests additionally require `REASONINGKIT_RUN_HEAVY=1` — they are
tens of minutes of sustained inference and assume the device is plugged in
and foregrounded. The `.milestone` tag is carried by exactly one test,
`techniqueLadderBeatsGreedyBaselineOnDev25`: deliberately red until an
enhanced configuration beats the recorded out-of-the-box baseline on dev25,
and never deleted to make the suite green — it is the project's definition
of done.

CLI (see the root justfile):

```sh
just kit-test          # UnitOnly
just kit-test-full     # DeviceFull
just kit-test-heavy    # DeviceFull + heavy (overnight-class)
```

Xcode: after adding the ReasoningKit package to the project, attach these
`.xctestplan` files to the scheme (they set the same environment variables).
If Xcode complains about `containerPath`, re-select the ReasoningKitTests
target in the plan editor once — the env-var entries are the load-bearing
part.

`.device` runs need an Apple-Intelligence-capable machine with the model
downloaded and ready; `TestEnvironment.appleFMUsable` checks that and skips
with an explanatory message otherwise, so a run on ineligible hardware is
quiet rather than noisy.

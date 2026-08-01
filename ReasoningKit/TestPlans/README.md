# Test plans

Two plans per plan R4, enforced at *runtime* by `TestEnvironment` (env vars),
so `swift test` on the CLI behaves identically to Xcode:

| Plan | Runs | Selects via |
|---|---|---|
| `UnitOnly` | `.unit` only — everything else skips cleanly | `REASONINGKIT_TESTPLAN=UnitOnly` |
| `DeviceFull` | everything except `.heavy`; `.device`/`.parity` skip with an explanatory message when the artifact/fixture/FM runtime is absent | default (unset) or `REASONINGKIT_TESTPLAN=DeviceFull` |

`.heavy` tests additionally require `REASONINGKIT_RUN_HEAVY=1` (tens of minutes
of sustained inference: plugged in, foregrounded — plan §6.3). `.milestone`
tests only gate on the heavy flag, so an explicit heavy run shows them **red**
(missing checkpoint artifacts and all) — they are the roadmap, not noise.

CLI (see the root justfile):

```sh
just kit-test          # UnitOnly
just kit-test-full     # DeviceFull
just kit-test-heavy    # DeviceFull + heavy (overnight-class)
```

Xcode: after adding the ReasoningKit package to the project, attach these
`.xctestplan` files to the scheme (they set the same environment variables).
If Xcode complains about `containerPath`, re-select the ReasoningKitTests
target in the plan editor once — the env-var entries are the load-bearing part.

Model artifacts for `.device` runs resolve via `ModelStore`: drop bundles in
`$REASONINGKIT_MODEL_DIR` or `~/Library/Application Support/ReasoningKit/Models/`,
named `<BackendID>.aimodel` (see `tools/export_model.sh`).

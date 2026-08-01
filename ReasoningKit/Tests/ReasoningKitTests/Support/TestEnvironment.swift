import Foundation
import Testing
import ReasoningKit

/// Runtime enforcement of the two test plans (plan R4):
///
/// - `UnitOnly`  — only `.unit` tests run; everything else skips. Selected by
///   `REASONINGKIT_TESTPLAN=UnitOnly` (the UnitOnly.xctestplan sets it).
/// - `DeviceFull` — everything except `.heavy`, with `.device`/`.parity`
///   tests additionally gated on model availability / fixture presence so
///   they skip cleanly (with a message naming the fix) instead of erroring.
///   This is the default when the variable is unset.
///
/// `.heavy` tests additionally require `REASONINGKIT_RUN_HEAVY=1` — they are
/// tens of minutes of sustained inference and assume the device is plugged in
/// and foregrounded (plan §6.3).
enum TestEnvironment {
    static let planVariable = "REASONINGKIT_TESTPLAN"
    static let heavyVariable = "REASONINGKIT_RUN_HEAVY"

    enum Plan: String {
        case unitOnly = "UnitOnly"
        case deviceFull = "DeviceFull"
    }

    static var plan: Plan {
        guard let raw = ProcessInfo.processInfo.environment[planVariable],
              let plan = Plan(rawValue: raw) else {
            return .deviceFull
        }
        return plan
    }

    /// Gate for `.device`/`.parity`/`.heavy` tests: false under UnitOnly.
    static var nonUnitEnabled: Bool { plan != .unitOnly }

    static var runHeavy: Bool {
        nonUnitEnabled && ProcessInfo.processInfo.environment[heavyVariable] == "1"
    }

    static let heavySkipMessage =
        "Heavy test: set REASONINGKIT_RUN_HEAVY=1 to run (plugged in, app foregrounded — plan §6.3)."

    // MARK: - Model availability gate

    /// Device tests need the framework AND a usable model (an Apple
    /// Intelligence-capable device with Apple Intelligence on and the model
    /// downloaded). Skipping when unavailable is correct: the availability
    /// mapping test itself has its own weaker, non-skipping check.
    static var appleFMUsable: Bool {
        guard nonUnitEnabled, AppleFMBackend.isRuntimeAvailable else { return false }
        return AppleFMBackend().status == .available
    }

    static let appleFMSkipMessage =
        "Apple FM unavailable here (needs an Apple Intelligence-enabled device/Mac with the model ready)."

}

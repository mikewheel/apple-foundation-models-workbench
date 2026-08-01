import Foundation

/// Package-wide error type. Per plan R3, every stubbed production method throws
/// `.unimplemented(#function)` so the test suite compiles and runs red — a
/// suite that fails to build is not a deliverable; a red one is.
public enum ReasoningKitError: Error, Equatable, CustomStringConvertible {
    /// The method exists so tests compile, but the chapter that implements it
    /// hasn't been reached yet. The associated value is the symbol (#function).
    case unimplemented(String)

    /// A model artifact (.aimodel / .llmasset bundle) is not present on this
    /// machine. `hint` names the export command that produces it (plan §2).
    case artifactMissing(BackendID, hint: String)

    /// A bundled dataset or fixture resource is absent (e.g. math500_test.json
    /// before tools/record_fixtures.py has been run).
    case resourceMissing(String)

    /// Input violated a documented precondition (e.g. an SFT trace with empty
    /// content, book §8.2 — an error, never a silently empty string).
    case invalidInput(String)

    /// The backend exists but is not usable here (e.g. FoundationModels not
    /// available on this OS / device).
    case backendUnavailable(BackendID, reason: String)

    public var description: String {
        switch self {
        case .unimplemented(let symbol):
            return "ReasoningKit: \(symbol) is not implemented yet (red by design — see REASONING_MODEL_TDD_PLAN.md)."
        case .artifactMissing(let id, let hint):
            return "ReasoningKit: no model artifact for \(id.rawValue). \(hint)"
        case .resourceMissing(let name):
            return "ReasoningKit: missing bundled resource \(name)."
        case .invalidInput(let why):
            return "ReasoningKit: invalid input — \(why)"
        case .backendUnavailable(let id, let reason):
            return "ReasoningKit: backend \(id.rawValue) unavailable — \(reason)"
        }
    }
}

/// Thrown when a caller requests a capability a backend honestly does not have
/// (plan §1's capability matrix). The asymmetry between tracks is a finding,
/// not a bug: e.g. requesting logprob scoring on the Apple FM backend must
/// throw rather than silently degrade (ch. 5 amendment).
public enum CapabilityError: Error, Equatable {
    /// Logprob scoring needs `.logprobScoring` (teacher-forced token access);
    /// Track A (Apple Foundation Models) never has it.
    case logprobUnsupported

    /// Generic gate: the operation needs `required`, the backend lacks it.
    case missingCapability(required: BackendCapabilities)
}

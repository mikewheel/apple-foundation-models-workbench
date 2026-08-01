import Foundation

/// Package-wide error type. Per plan R3, every stubbed production method throws
/// `.unimplemented(#function)` so the test suite compiles and runs red — a
/// suite that fails to build is not a deliverable; a red one is.
public enum ReasoningKitError: Error, Equatable, CustomStringConvertible {
    /// The method exists so tests compile, but the chapter that implements it
    /// hasn't been reached yet. The associated value is the symbol (#function).
    case unimplemented(String)

    /// A bundled dataset or fixture resource is absent (e.g. math500_test.json
    /// before tools/record_fixtures.py has been run).
    case resourceMissing(String)

    /// Input violated a documented precondition (e.g. an SFT trace with empty
    /// content, book §8.2 — an error, never a silently empty string).
    case invalidInput(String)

    /// The backend exists but is not usable here (e.g. FoundationModels not
    /// available on this OS / device).
    case backendUnavailable(BackendID, reason: String)

    /// The system model declined the request (guardrail / refusal). A refusal
    /// is its own category, never folded into "wrong" (plan §6.5) — the eval
    /// harness maps this to `Verdict.refused`.
    case refused(String)

    /// The system model throttled us and the backend's bounded retries did not
    /// outlast it. Unattended batches of hundreds of calls are exactly the
    /// shape of workload that hits this, so it gets its own category rather
    /// than dissolving into a generic error in the run log. `resetDate` is the
    /// framework's hint for when the window reopens (nil on iOS/macOS 26,
    /// whose API carries no hint).
    case rateLimited(resetDate: Date?)

    /// Prompt plus requested response cap exceeded the model's 4,096-token
    /// context window. A configuration problem — the run is measuring the
    /// budget, not the model — so it must not read like a model failure.
    case contextOverflow(String)

    public var description: String {
        switch self {
        case .unimplemented(let symbol):
            return "ReasoningKit: \(symbol) is not implemented yet (red by design)."
        case .resourceMissing(let name):
            return "ReasoningKit: missing bundled resource \(name)."
        case .invalidInput(let why):
            return "ReasoningKit: invalid input — \(why)"
        case .backendUnavailable(let id, let reason):
            return "ReasoningKit: backend \(id.rawValue) unavailable — \(reason)"
        case .refused(let why):
            return "ReasoningKit: the model declined the request — \(why)"
        case .rateLimited(let resetDate):
            let hint = resetDate.map { " (limit resets \($0))" } ?? ""
            return "ReasoningKit: the system model rate-limited the request and retries were exhausted\(hint)"
        case .contextOverflow(let detail):
            return "ReasoningKit: context window exceeded — \(detail)"
        }
    }
}

/// Thrown when a caller requests a capability a backend honestly does not
/// have. Requesting logprob scoring on Apple's model must throw rather than
/// silently degrade — the refusal is the finding (ch. 5 amendment).
public enum CapabilityError: Error, Equatable {
    /// Logprob scoring needs `.logprobScoring` (teacher-forced token access),
    /// which Apple Foundation Models does not expose.
    case logprobUnsupported

    /// Generic gate: the operation needs `required`, the backend lacks it.
    case missingCapability(required: BackendCapabilities)
}

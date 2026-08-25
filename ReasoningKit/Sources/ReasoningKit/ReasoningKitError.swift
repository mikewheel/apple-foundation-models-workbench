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

    /// The on-device safety classifier that gates every generation failed to
    /// *run*. Emphatically not `.refused`: there the guardrail ran and
    /// returned a verdict on the content, which is a fact about the prompt.
    /// Here it broke before reaching one, which is a fact about the device —
    /// a maths benchmark trips this exactly as often as anything else does.
    /// Transient, so `AppleFMBackend` retries it (see `isTransient`).
    case guardrailUnavailable(domain: String, code: Int, detail: String)

    /// The framework gave up waiting on the model. Transient, and its own
    /// category so it is not mistaken for the model producing nothing.
    case timedOut(String)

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
        case .guardrailUnavailable(let domain, let code, let detail):
            return "ReasoningKit: the on-device safety check failed to run (\(domain) \(code)) — \(detail)"
        case .timedOut(let detail):
            return "ReasoningKit: the model timed out — \(detail)"
        }
    }

    /// Whether retrying this error could plausibly succeed. Drives
    /// `AppleFMBackend`'s retry loop: a refusal or a context overflow is
    /// deterministic and retrying it only burns battery, while a throttle, a
    /// timeout, and a safety check that failed to run are all transient.
    public var isTransient: Bool {
        switch self {
        case .rateLimited, .guardrailUnavailable, .timedOut:
            return true
        case .unimplemented, .resourceMissing, .invalidInput,
             .backendUnavailable, .refused, .contextOverflow:
            return false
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

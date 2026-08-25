import Foundation

// Failure telemetry. Until now a failed generation left exactly one trace: a
// row with `verdict == .error` and a sentence built from
// `error.localizedDescription`. That is enough to see THAT a run spoiled and
// nothing at all about WHY — `NSError`'s default sentence for an error with no
// localized description is "The operation couldn't be completed", which
// describes every failure equally badly.
//
// The two questions this file exists to answer are the two a spoiled batch
// actually raises: what happened on this one problem, and what is going wrong
// most often across the run.

/// Which arm of a comparison a failure belongs to.
public enum EvalArm: String, Codable, Sendable, Equatable, CaseIterable {
    case baseline
    case enhanced
}

/// A stable, aggregatable taxonomy of the ways a generation can fail.
///
/// Coarser than an `NSError` domain/code pair (which stays on the record for
/// drill-down) and finer than `Verdict`, which only has room for "refused" and
/// "error". The point of the middle layer is that the categories mean
/// different things to whoever is reading a spoiled run: `.refused` is the
/// model's answer, `.rateLimited` and `.guardrailUnavailable` are the system
/// getting in the way, `.contextOverflow` is the harness misconfigured, and
/// `.grading` is our own verifier throwing.
public enum FailureCategory: String, Codable, Sendable, Equatable, CaseIterable {
    /// The model declined the request. A finding, not a fault.
    case refused
    /// Throttled, and the backend's bounded retries did not outlast it.
    case rateLimited
    /// Prompt + response cap exceeded the context window. Our configuration.
    case contextOverflow
    /// The framework gave up waiting on the model.
    case timeout
    /// The safety classifier that gates every generation failed to *run* —
    /// distinct from `.refused`, where it ran and returned a verdict. See
    /// `RunFailure.guardrailSubsystemDomains`.
    case guardrailUnavailable
    /// The request asked for something this model does not support (a
    /// capability, a locale, a generation guide, transcript content).
    case unsupported
    /// The backend itself is not usable here (no framework, model not ready).
    case backendUnavailable
    /// Our own answer extraction / normalization / grading threw. Not the
    /// model's failure — the verifier's.
    case grading
    /// The run was stopped; the in-flight request unwound.
    case cancelled
    /// Anything not yet classified. A category that grows is a bug report.
    case unknown

    /// How to read this category in one line, for the UI and for reports.
    public var summary: String {
        switch self {
        case .refused: return "The model declined to answer."
        case .rateLimited: return "The system model throttled the run and retries ran out."
        case .contextOverflow: return "Prompt plus response cap exceeded the context window."
        case .timeout: return "The framework timed out waiting for the model."
        case .guardrailUnavailable: return "The on-device safety check failed to run."
        case .unsupported: return "The request asked for something this model doesn't support."
        case .backendUnavailable: return "The model backend isn't usable on this device."
        case .grading: return "The verifier threw while grading the response."
        case .cancelled: return "The request was cancelled."
        case .unknown: return "Unclassified failure."
        }
    }

    /// Whether a retry is worth attempting. A refusal and a context overflow
    /// are deterministic — retrying them just burns battery and inflates the
    /// call count. A throttle, a timeout, or a safety-check that failed to run
    /// are all transient by nature.
    public var isTransient: Bool {
        switch self {
        case .rateLimited, .timeout, .guardrailUnavailable:
            return true
        case .refused, .contextOverflow, .unsupported, .backendUnavailable,
             .grading, .cancelled, .unknown:
            return false
        }
    }
}

/// One link in an `NSError` chain, flattened for storage.
public struct UnderlyingFailure: Codable, Sendable, Equatable {
    public var domain: String
    public var code: Int
    public var message: String

    public init(domain: String, code: Int, message: String) {
        self.domain = domain
        self.code = code
        self.message = message
    }

    public var signature: String { "\(domain)#\(code)" }
}

/// Everything worth keeping about one failed generation.
///
/// Deliberately flat and `Codable`: it is persisted inside runs that are
/// already on disk, and every field has to survive a round trip through JSON
/// without a custom coder.
public struct RunFailure: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var category: FailureCategory
    /// `NSError` domain of the outermost error, or the Swift type name when
    /// the error does not bridge to a meaningful domain.
    public var domain: String
    public var code: Int
    /// The best human-readable text available — a framework `debugDescription`
    /// where there is one, otherwise `localizedDescription`.
    public var message: String
    /// Foundation Models attaches a `metadata` dictionary to every
    /// `LanguageModelError` case. It was being discarded; it is often the only
    /// thing that names the actual cause.
    public var metadata: [String: String]
    /// The `NSError` chain beneath the outermost error, outermost first. The
    /// guardrail failures this file was written for hide their real identity
    /// here rather than at the top level.
    public var underlying: [UnderlyingFailure]
    /// How many attempts were made in total (1 = failed on the first try).
    public var attempts: Int
    /// True when a later retry succeeded and this failure never reached a row.
    /// Recovered failures are the ones that would otherwise vanish completely,
    /// and they are the early warning that a run is degrading.
    public var recovered: Bool
    public var arm: EvalArm?
    /// The problem this failed on, when the failure happened inside a run.
    public var uniqueID: String?
    /// Thermal state at the moment of failure — the phone getting hot is a
    /// prime suspect for anything transient.
    public var thermalState: String
    public var occurredAt: Date

    public init(
        id: UUID = UUID(),
        category: FailureCategory,
        domain: String,
        code: Int,
        message: String,
        metadata: [String: String] = [:],
        underlying: [UnderlyingFailure] = [],
        attempts: Int = 1,
        recovered: Bool = false,
        arm: EvalArm? = nil,
        uniqueID: String? = nil,
        thermalState: String = SystemMetricsProbe.thermalStateNow(),
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.category = category
        self.domain = domain
        self.code = code
        self.message = message
        self.metadata = metadata
        self.underlying = underlying
        self.attempts = attempts
        self.recovered = recovered
        self.arm = arm
        self.uniqueID = uniqueID
        self.thermalState = thermalState
        self.occurredAt = occurredAt
    }

    /// `domain#code` — the key failures are tallied under. Coarser than the
    /// message (which can embed a token count or a date) so that a hundred
    /// instances of one problem aggregate into one line.
    public var signature: String { "\(domain)#\(code)" }

    /// The signature that best identifies the *cause* rather than the wrapper.
    ///
    /// `signature` alone is close to useless for the failures this file was
    /// written for: once the backend has translated one into a
    /// `ReasoningKitError`, its domain and code describe our own enum, and
    /// every distinct guardrail fault collapses onto the same pair. The real
    /// identity is in the metadata the translation preserved, or failing that
    /// in the underlying-error chain.
    public var causeSignature: String {
        if let recorded = metadata["guardrailSubsystem"] { return recorded }
        if let hit = underlying.first(where: { Self.isGuardrailSubsystem($0.domain) }) {
            return hit.signature
        }
        return signature
    }

    // MARK: - Capture

    /// Apple's on-device safety classifier lives in these private frameworks.
    /// A failure surfacing from one of them means the *check* broke, not that
    /// the content was judged unsafe — the judgement path throws a
    /// `LanguageModelError.guardrailViolation` instead.
    static let guardrailSubsystemDomains: Set<String> = [
        "com.apple.SensitiveContentAnalysis",
        "com.apple.SensitiveContentAnalysisML",
    ]

    static func isGuardrailSubsystem(_ domain: String) -> Bool {
        guardrailSubsystemDomains.contains(domain)
            || domain.hasPrefix("com.apple.SensitiveContentAnalysis")
    }

    /// Builds a record from any thrown error, walking the `NSError` chain.
    ///
    /// The chain walk is the load-bearing part: the failure that prompted this
    /// whole file identifies itself only in an underlying error, so a capture
    /// that looked at the top level alone would file it as `.unknown`.
    public static func capture(
        _ error: Error,
        attempts: Int = 1,
        recovered: Bool = false,
        arm: EvalArm? = nil,
        uniqueID: String? = nil,
        thermalState: String = SystemMetricsProbe.thermalStateNow(),
        occurredAt: Date = Date()
    ) -> RunFailure {
        let chain = Self.chain(of: error)
        let ns = error as NSError
        let category = Self.classify(error, chain: chain)
        return RunFailure(
            category: category,
            domain: ns.domain,
            code: ns.code,
            message: Self.message(for: error),
            metadata: Self.metadata(of: error),
            underlying: chain,
            attempts: attempts,
            recovered: recovered,
            arm: arm,
            uniqueID: uniqueID,
            thermalState: thermalState,
            occurredAt: occurredAt)
    }

    /// The `NSError` chain beneath `error`, outermost first, following both
    /// the single- and multiple-underlying-error keys. Depth-capped because
    /// nothing stops a framework from handing back a cycle.
    static func chain(of error: Error, limit: Int = 8) -> [UnderlyingFailure] {
        var out: [UnderlyingFailure] = []
        var frontier: [Error] = [error as NSError]
        var depth = 0
        while !frontier.isEmpty, depth < limit {
            var next: [Error] = []
            for item in frontier {
                let ns = item as NSError
                if depth > 0 {
                    out.append(UnderlyingFailure(
                        domain: ns.domain, code: ns.code, message: ns.localizedDescription))
                }
                if let under = ns.userInfo[NSUnderlyingErrorKey] as? Error {
                    next.append(under)
                }
                if let many = ns.userInfo[NSMultipleUnderlyingErrorsKey] as? [Error] {
                    next.append(contentsOf: many)
                }
            }
            frontier = next
            depth += 1
        }
        return out
    }

    /// Best available human text. `localizedDescription` is the last resort
    /// on purpose: for an error with no localized strings it produces the
    /// uselessly generic "The operation couldn't be completed."
    static func message(for error: Error) -> String {
        if let kit = error as? ReasoningKitError {
            return kit.description
        }
        if let debug = FoundationModelsBridge.debugDescription(of: error), !debug.isEmpty {
            return debug
        }
        let ns = error as NSError
        if let reason = ns.localizedFailureReason, !reason.isEmpty {
            return "\(ns.localizedDescription) — \(reason)"
        }
        return ns.localizedDescription
    }

    /// Foundation Models' per-case `metadata` dictionary, stringified.
    /// Values are `any Sendable`, so they are rendered rather than stored raw.
    static func metadata(of error: Error) -> [String: String] {
        var out: [String: String] = [:]
        for (key, value) in FoundationModelsBridge.metadata(of: error) {
            out[key] = String(describing: value)
        }
        // Detail carried in our own cases' associated values. The reset hint
        // in particular is the only clue about how long a throttle lasted, so
        // it has to survive into the record rather than living only in the
        // error that produced it.
        if let kit = error as? ReasoningKitError {
            switch kit {
            case .rateLimited(let resetDate):
                if let resetDate {
                    out["resetDate"] = ISO8601DateFormatter().string(from: resetDate)
                }
            case .guardrailUnavailable(let domain, let code, let detail):
                out["guardrailSubsystem"] = "\(domain)#\(code)"
                out["guardrailDetail"] = detail
            default:
                break
            }
        }
        // A guardrail-subsystem failure carries no metadata of its own, so
        // record where in the chain it was found — that is the finding.
        let ns = error as NSError
        if !isGuardrailSubsystem(ns.domain),
           let hit = chain(of: error).first(where: { isGuardrailSubsystem($0.domain) }) {
            out["guardrailSubsystem"] = hit.signature
        }
        return out
    }

    /// Maps an error onto the taxonomy. Our own `ReasoningKitError` wins,
    /// since the backend has already done the framework-specific translation;
    /// past that, the `NSError` chain decides.
    static func classify(_ error: Error, chain: [UnderlyingFailure]) -> FailureCategory {
        if error is CancellationError { return .cancelled }

        if let kit = error as? ReasoningKitError {
            switch kit {
            case .refused: return .refused
            case .rateLimited: return .rateLimited
            case .contextOverflow: return .contextOverflow
            case .guardrailUnavailable: return .guardrailUnavailable
            case .timedOut: return .timeout
            case .backendUnavailable: return .backendUnavailable
            case .invalidInput, .resourceMissing, .unimplemented: return .grading
            }
        }
        if error is CapabilityError { return .unsupported }

        let ns = error as NSError
        if isGuardrailSubsystem(ns.domain) { return .guardrailUnavailable }
        if chain.contains(where: { isGuardrailSubsystem($0.domain) }) { return .guardrailUnavailable }
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut { return .timeout }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError { return .cancelled }
        return .unknown
    }
}

// MARK: - Aggregation

/// A run's failures, counted the ways worth counting. Computed on demand from
/// the rows rather than stored, so it can never drift from them and older
/// saved runs get the same analysis as new ones.
public struct FailureBreakdown: Sendable, Equatable {
    /// Failures that reached a row (the run actually lost these problems).
    public var terminal: [RunFailure]
    /// Failures a retry recovered from. Invisible in the scores, and the
    /// leading indicator that a run is degrading.
    public var recovered: [RunFailure]
    /// Denominator for the rates: generation attempts the run made.
    public var attemptCount: Int

    public init(terminal: [RunFailure], recovered: [RunFailure], attemptCount: Int) {
        self.terminal = terminal
        self.recovered = recovered
        self.attemptCount = attemptCount
    }

    public var all: [RunFailure] { terminal + recovered }
    public var isEmpty: Bool { all.isEmpty }

    /// Counts by category, most frequent first.
    public func byCategory(includeRecovered: Bool = true) -> [(category: FailureCategory, count: Int)] {
        tally(includeRecovered ? all : terminal, key: { $0.category })
            .map { (category: $0.key, count: $0.value) }
            .sorted { ($0.count, $0.category.rawValue) > ($1.count, $1.category.rawValue) }
    }

    /// Counts by `domain#code`, most frequent first. The drill-down under a
    /// category: two different guardrail codes are two different bugs.
    public func bySignature(includeRecovered: Bool = true) -> [(signature: String, count: Int)] {
        tally(includeRecovered ? all : terminal, key: { $0.causeSignature })
            .map { (signature: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.signature) > ($1.count, $0.signature) }
    }

    /// Counts by arm — a technique that fails more than the baseline is a
    /// finding about the technique, not about the model.
    public func byArm(includeRecovered: Bool = true) -> [(arm: EvalArm, count: Int)] {
        let source = (includeRecovered ? all : terminal).compactMap(\.arm)
        return tally(source, key: { $0 })
            .map { (arm: $0.key, count: $0.value) }
            .sorted { ($0.count, $0.arm.rawValue) > ($1.count, $1.arm.rawValue) }
    }

    /// Share of all generation attempts that failed at least once, recovered
    /// or not. The honest headline: a run that retried its way to a clean
    /// score still met the same number of failures.
    public var attemptFailureRate: Double {
        attemptCount > 0 ? Double(all.count) / Double(attemptCount) : 0
    }

    private func tally<T: Hashable, E>(_ items: [E], key: (E) -> T) -> [T: Int] {
        var counts: [T: Int] = [:]
        for item in items { counts[key(item), default: 0] += 1 }
        return counts
    }

    /// Builds the breakdown for a finished (or partial) comparison run.
    public static func of(_ run: ComparisonRun) -> FailureBreakdown {
        var terminal: [RunFailure] = []
        for row in run.rows {
            if let f = row.baseline.failure { terminal.append(f) }
            if let f = row.enhanced.failure { terminal.append(f) }
        }
        return FailureBreakdown(
            terminal: terminal,
            recovered: run.recoveredFailures,
            attemptCount: run.metrics.modelCalls)
    }

    /// Same analysis for a plain `EvalReport`.
    public static func of(_ report: EvalReport) -> FailureBreakdown {
        FailureBreakdown(
            terminal: report.rows.compactMap(\.failure),
            recovered: [],
            attemptCount: report.rows.count)
    }
}

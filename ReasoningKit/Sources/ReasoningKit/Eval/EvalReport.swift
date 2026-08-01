import Foundation

/// Per-problem outcome. `refused` and `error` are their own categories, never
/// folded into "wrong": the system model can decline or rate-limit in ways
/// the open model won't (plan §6.5).
public enum Verdict: String, Sendable, Codable, Equatable {
    case correct
    case incorrect
    case refused
    case error
}

public struct EvalRow: Sendable, Codable, Equatable {
    public var uniqueID: String
    public var verdict: Verdict
    public var extractedAnswer: String
    /// Track B: exact; Track A: nil (the asymmetry is reported as such).
    public var tokenCount: Int?
    public var latency: TimeInterval
    /// Character count of the response text (response-length analysis works
    /// on both tracks even where tokens are hidden).
    public var responseLength: Int
    /// Plan §6.2: a prompt+generation that would overflow the fixed context
    /// truncates and marks the row, never crashes.
    public var truncated: Bool

    public init(
        uniqueID: String,
        verdict: Verdict,
        extractedAnswer: String,
        tokenCount: Int?,
        latency: TimeInterval,
        responseLength: Int,
        truncated: Bool = false
    ) {
        self.uniqueID = uniqueID
        self.verdict = verdict
        self.extractedAnswer = extractedAnswer
        self.tokenCount = tokenCount
        self.latency = latency
        self.responseLength = responseLength
        self.truncated = truncated
    }
}

/// One eval run's full record (plan ch. 3 amendment): backend, prompt
/// variant, sampling spec, per-problem rows, aggregate accuracy, and average
/// response length (Exercise 3.2). Persisted as JSON into Application
/// Support; the app renders past reports.
public struct EvalReport: Sendable, Codable, Equatable {
    public var backend: BackendID
    public var promptVariant: PromptVariant
    public var sampling: SamplingSpec
    public var rows: [EvalRow]
    public var accuracy: Double
    public var avgResponseLength: Double
    public var startedAt: Date
    public var finishedAt: Date
    /// Which dataset the run covered (e.g. "dev25", "math500").
    public var dataset: String

    /// Aggregates (accuracy over non-error rows, avgResponseLength) are
    /// computed here so synthetic-report tests can pin them (Exercise 3.2).
    public static func build(
        backend: BackendID,
        promptVariant: PromptVariant,
        sampling: SamplingSpec,
        dataset: String,
        rows: [EvalRow],
        startedAt: Date,
        finishedAt: Date
    ) throws -> EvalReport {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Report persistence in Application Support (append-only; past runs are the
/// experiment log).
public enum EvalReportStore {
    public static func save(_ report: EvalReport) throws -> URL {
        throw ReasoningKitError.unimplemented(#function)
    }

    public static func listReports() throws -> [URL] {
        throw ReasoningKitError.unimplemented(#function)
    }

    public static func load(from url: URL) throws -> EvalReport {
        throw ReasoningKitError.unimplemented(#function)
    }
}

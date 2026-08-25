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
    /// Always nil on this stack — tokens are hidden behind the API. Kept so
    /// reports stay comparable if a token-aware backend is ever added.
    public var tokenCount: Int?
    public var latency: TimeInterval
    /// Character count of the response text — the measurable stand-in for
    /// response length when tokens are hidden. RLVR-style "responses get
    /// longer" analysis still works in characters.
    public var responseLength: Int
    /// A generation that hits the response-token cap marks the row instead of
    /// silently looking like a short answer (plan §6.2).
    public var truncated: Bool
    /// What went wrong, when the verdict is `.error` or `.refused`. The
    /// verdict says only which of the two happened; this says which failure it
    /// was, with the domain, code, framework metadata and underlying-error
    /// chain needed to tell one anonymous `.error` from another. Optional so
    /// runs recorded before this field existed still decode.
    public var failure: RunFailure?

    public init(
        uniqueID: String,
        verdict: Verdict,
        extractedAnswer: String,
        tokenCount: Int?,
        latency: TimeInterval,
        responseLength: Int,
        truncated: Bool = false,
        failure: RunFailure? = nil
    ) {
        self.uniqueID = uniqueID
        self.verdict = verdict
        self.extractedAnswer = extractedAnswer
        self.tokenCount = tokenCount
        self.latency = latency
        self.responseLength = responseLength
        self.truncated = truncated
        self.failure = failure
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

    /// Aggregates are computed here so synthetic-report tests can pin them
    /// (Exercise 3.2). Accuracy counts only `.correct` in the numerator with
    /// ALL rows in the denominator — a refused or errored problem is its own
    /// category but is not free. avgResponseLength is the mean over all rows.
    /// Empty rows → both aggregates are 0.
    public static func build(
        backend: BackendID,
        promptVariant: PromptVariant,
        sampling: SamplingSpec,
        dataset: String,
        rows: [EvalRow],
        startedAt: Date,
        finishedAt: Date
    ) throws -> EvalReport {
        let count = Double(rows.count)
        let correct = rows.count(where: { $0.verdict == .correct })
        let totalLength = rows.reduce(0) { $0 + $1.responseLength }
        return EvalReport(
            backend: backend,
            promptVariant: promptVariant,
            sampling: sampling,
            rows: rows,
            accuracy: rows.isEmpty ? 0 : Double(correct) / count,
            avgResponseLength: rows.isEmpty ? 0 : Double(totalLength) / count,
            startedAt: startedAt,
            finishedAt: finishedAt,
            dataset: dataset)
    }
}

/// Shared on-disk layout: everything this package persists lives under
/// Application Support/ReasoningKit/. Used by the report store, baselines,
/// and the run logger.
enum ReasoningKitStorage {
    /// `Application Support/ReasoningKit[/component]`, created as needed.
    static func directory(_ component: String? = nil) throws -> URL {
        guard let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else {
            throw ReasoningKitError.backendUnavailable(
                .appleFM, reason: "no Application Support directory on this platform")
        }
        var dir = support.appendingPathComponent("ReasoningKit", isDirectory: true)
        if let component {
            dir = dir.appendingPathComponent(component, isDirectory: true)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// ISO8601-ish filename component: fractional seconds so back-to-back
    /// writes still sort chronologically by name, ":" replaced for
    /// filesystem friendliness.
    static func timestampComponent(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date).replacingOccurrences(of: ":", with: "-")
    }

    /// Fresh per-use (JSONEncoder is not Sendable). Single-line output on
    /// purpose: the run log is JSONL.
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Report persistence in Application Support (append-only; past runs are the
/// experiment log).
public enum EvalReportStore {
    /// `Application Support/ReasoningKit/Reports/<timestamp>-<suffix>.json`.
    /// The random suffix keeps two saves in the same instant from colliding.
    public static func save(_ report: EvalReport) throws -> URL {
        let dir = try ReasoningKitStorage.directory("Reports")
        let name = "\(ReasoningKitStorage.timestampComponent())-\(UUID().uuidString.prefix(8)).json"
        let url = dir.appendingPathComponent(name)
        try ReasoningKitStorage.encoder.encode(report).write(to: url, options: .atomic)
        return url
    }

    /// All persisted reports, sorted by filename — chronological, since names
    /// lead with a fixed-width timestamp.
    public static func listReports() throws -> [URL] {
        let dir = try ReasoningKitStorage.directory("Reports")
        return try FileManager.default
            .contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public static func load(from url: URL) throws -> EvalReport {
        try ReasoningKitStorage.decoder.decode(EvalReport.self, from: Data(contentsOf: url))
    }
}

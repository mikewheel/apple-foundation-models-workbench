import Foundation

/// One logged run: generation stats plus optional per-step entropy trace
/// (chapter 2 stats helper + chapter 7 live-entropy amendment).
public struct RunLogEntry: Sendable, Codable, Equatable {
    public var label: String
    public var backend: BackendID
    public var timestamp: Date
    public var text: String
    public var tokenCount: Int?
    public var wallTime: TimeInterval
    public var tokensPerSecond: Double?
    public var sampling: SamplingSpec
    /// Per-decode-step next-token policy entropy (Track B only).
    public var entropyTrace: [Double]?

    public init(
        label: String,
        backend: BackendID,
        timestamp: Date,
        text: String,
        tokenCount: Int?,
        wallTime: TimeInterval,
        tokensPerSecond: Double?,
        sampling: SamplingSpec,
        entropyTrace: [Double]? = nil
    ) {
        self.label = label
        self.backend = backend
        self.timestamp = timestamp
        self.text = text
        self.tokenCount = tokenCount
        self.wallTime = wallTime
        self.tokensPerSecond = tokensPerSecond
        self.sampling = sampling
        self.entropyTrace = entropyTrace
    }
}

/// Append-only JSONL run log in Application Support. No absolute performance
/// thresholds live in tests (thermal variance makes them flaky); the log is
/// what the phone-vs-Mac-vs-book-table analysis reads (Ch02 test 8).
public actor RunLogger {
    public static let shared = RunLogger()

    public init() {}

    /// Appends an entry; returns the log file URL.
    @discardableResult
    public func log(_ entry: RunLogEntry) throws -> URL {
        throw ReasoningKitError.unimplemented("RunLogger.log")
    }

    public func log(result: GenerationResult, label: String, entropyTrace: [Double]? = nil) throws -> URL {
        throw ReasoningKitError.unimplemented("RunLogger.log(result:)")
    }
}

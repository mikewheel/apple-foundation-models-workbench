import Foundation

/// One logged run's generation stats (the book's chapter 2 stats helper).
public struct RunLogEntry: Sendable, Codable, Equatable {
    public var label: String
    public var backend: BackendID
    public var timestamp: Date
    public var text: String
    public var tokenCount: Int?
    public var wallTime: TimeInterval
    public var tokensPerSecond: Double?
    public var sampling: SamplingSpec
    public init(
        label: String,
        backend: BackendID,
        timestamp: Date,
        text: String,
        tokenCount: Int?,
        wallTime: TimeInterval,
        tokensPerSecond: Double?,
        sampling: SamplingSpec
    ) {
        self.label = label
        self.backend = backend
        self.timestamp = timestamp
        self.text = text
        self.tokenCount = tokenCount
        self.wallTime = wallTime
        self.tokensPerSecond = tokensPerSecond
        self.sampling = sampling
    }
}

/// Append-only JSONL run log in Application Support. No absolute performance
/// thresholds live in tests (thermal variance makes them flaky); the log is
/// what after-the-fact analysis reads (Ch02 test 8).
public actor RunLogger {
    public static let shared = RunLogger()

    public init() {}

    /// Appends an entry as one JSON object per line to
    /// `Application Support/ReasoningKit/runlog.jsonl` (created on first
    /// write); returns the log file URL.
    @discardableResult
    public func log(_ entry: RunLogEntry) throws -> URL {
        let url = try ReasoningKitStorage.directory()
            .appendingPathComponent("runlog.jsonl")
        var line = try ReasoningKitStorage.encoder.encode(entry)
        line.append(0x0A) // newline terminator: one object per line
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
        return url
    }

    /// Convenience: wraps a `GenerationResult` in an entry stamped now.
    public func log(result: GenerationResult, label: String) throws -> URL {
        try log(RunLogEntry(
            label: label,
            backend: result.backend,
            timestamp: Date(),
            text: result.text,
            tokenCount: result.tokenCount,
            wallTime: result.wallTime,
            tokensPerSecond: result.tokensPerSecond,
            sampling: result.sampling))
    }
}

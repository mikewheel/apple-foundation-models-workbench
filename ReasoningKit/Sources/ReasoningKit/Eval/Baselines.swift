import Foundation

/// A recorded baseline (e.g. `Baselines.trackB.greedy.dev25`) that later
/// improvement tests compare against. Semantics: append-only — re-running
/// appends a new dated record, never overwrites (Ch03 test 13); the plan's
/// `.milestone` tests (6.10, 8.10) read these.
public struct BaselineRecord: Sendable, Codable, Equatable {
    public var backend: BackendID
    public var dataset: String
    public var sampling: SamplingSpec
    public var promptVariant: PromptVariant
    /// Distinguishes runs the other fields can't — e.g. "cot" for a run with
    /// the chapter 4 CoT suffix appended, "" for the plain template. Without
    /// this, a CoT record would be field-identical to the ch. 3 greedy
    /// baseline and shadow it for `latest(backend:dataset:)` consumers.
    public var label: String
    public var accuracy: Double
    public var avgResponseLength: Double
    public var recordedAt: Date

    public init(
        backend: BackendID,
        dataset: String,
        sampling: SamplingSpec,
        promptVariant: PromptVariant,
        label: String = "",
        accuracy: Double,
        avgResponseLength: Double,
        recordedAt: Date
    ) {
        self.backend = backend
        self.dataset = dataset
        self.sampling = sampling
        self.promptVariant = promptVariant
        self.label = label
        self.accuracy = accuracy
        self.avgResponseLength = avgResponseLength
        self.recordedAt = recordedAt
    }
}

public enum Baselines {
    /// Appends a dated record; never mutates existing ones. One file per
    /// record — `Application Support/ReasoningKit/Baselines/
    /// <backend>-<dataset>-<timestamp>-<suffix>.json` — so append-only holds
    /// by construction: the random suffix keeps two records taken in the same
    /// instant from colliding.
    public static func record(_ record: BaselineRecord) throws -> URL {
        let dir = try ReasoningKitStorage.directory("Baselines")
        let name = "\(record.backend.rawValue)-\(record.dataset)"
            + "-\(ReasoningKitStorage.timestampComponent(record.recordedAt))"
            + "-\(UUID().uuidString.prefix(8)).json"
        let url = dir.appendingPathComponent(name)
        try ReasoningKitStorage.encoder.encode(record).write(to: url, options: .atomic)
        return url
    }

    /// All records for a (backend, dataset), oldest first. `recordedAt`
    /// round-trips at second precision (ISO 8601), so ties break on filename,
    /// whose timestamp keeps fractional seconds. Undecodable historical
    /// siblings are skipped, not fatal.
    public static func records(backend: BackendID, dataset: String) throws -> [BaselineRecord] {
        let dir = try ReasoningKitStorage.directory("Baselines")
        let files = try FileManager.default
            .contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        let decoder = ReasoningKitStorage.decoder
        let matched: [(url: URL, record: BaselineRecord)] = files.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let record = try? decoder.decode(BaselineRecord.self, from: data),
                  record.backend == backend, record.dataset == dataset
            else { return nil }
            return (url, record)
        }
        return matched
            .sorted {
                if $0.record.recordedAt != $1.record.recordedAt {
                    return $0.record.recordedAt < $1.record.recordedAt
                }
                return $0.url.lastPathComponent < $1.url.lastPathComponent
            }
            .map(\.record)
    }

    /// Most recent record, or nil when none has been taken yet.
    public static func latest(backend: BackendID, dataset: String) throws -> BaselineRecord? {
        try records(backend: backend, dataset: dataset).last
    }
}

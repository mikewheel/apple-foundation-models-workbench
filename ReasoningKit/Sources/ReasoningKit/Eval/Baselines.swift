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
    public var accuracy: Double
    public var avgResponseLength: Double
    public var recordedAt: Date

    public init(
        backend: BackendID,
        dataset: String,
        sampling: SamplingSpec,
        promptVariant: PromptVariant,
        accuracy: Double,
        avgResponseLength: Double,
        recordedAt: Date
    ) {
        self.backend = backend
        self.dataset = dataset
        self.sampling = sampling
        self.promptVariant = promptVariant
        self.accuracy = accuracy
        self.avgResponseLength = avgResponseLength
        self.recordedAt = recordedAt
    }
}

public enum Baselines {
    /// Appends a dated record; never mutates existing ones.
    public static func record(_ record: BaselineRecord) throws -> URL {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// All records for a (backend, dataset), oldest first.
    public static func records(backend: BackendID, dataset: String) throws -> [BaselineRecord] {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Most recent record, or nil when none has been taken yet.
    public static func latest(backend: BackendID, dataset: String) throws -> BaselineRecord? {
        throw ReasoningKitError.unimplemented(#function)
    }
}

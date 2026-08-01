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

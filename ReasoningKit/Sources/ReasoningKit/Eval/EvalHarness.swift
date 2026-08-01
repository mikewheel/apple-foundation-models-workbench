import Foundation

/// End-to-end eval loop (book §3.9's `evaluate_math500_stream`, adapted):
/// async, strictly sequential per backend — one model instance; the phone is
/// not a GPU farm (and both backends' sessions are never held hot at once,
/// plan §6.4).
public struct EvalHarness: Sendable {
    public init() {}

    /// Runs one backend over the given problems, grading each response with
    /// the ch. 3 verifier, and returns the persisted report. Refusals and
    /// backend errors become their own verdicts. Context overflow truncates
    /// generation and marks the row (plan §6.2).
    public func run(
        backend: any TextGenerator,
        problems: [MathProblem],
        dataset: String,
        promptVariant: PromptVariant = .bookDefault,
        sampling: SamplingSpec = .greedy,
        maxNewTokens: Int = 2048,
        cotSuffix: Bool = false
    ) async throws -> EvalReport {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Checkpoint A/B comparison (ch. 6 amendment (c)): base vs. step-N artifacts
/// on the same problems — accuracy pair, mean-length pair, per-problem
/// verdict deltas. RLVR characteristically lengthens responses; the report
/// is where that shows up.
public struct ABComparisonReport: Sendable, Codable, Equatable {
    public var baseline: EvalReport
    public var candidate: EvalReport
    /// unique_ids whose verdicts differ between the two runs.
    public var verdictDeltas: [String]
    /// True iff at least one output differs between the models on the set —
    /// the "not byte-identical in behavior" assertion of Ch06 test 10.
    public var anyBehavioralDifference: Bool

    public init(baseline: EvalReport, candidate: EvalReport, verdictDeltas: [String], anyBehavioralDifference: Bool) {
        self.baseline = baseline
        self.candidate = candidate
        self.verdictDeltas = verdictDeltas
        self.anyBehavioralDifference = anyBehavioralDifference
    }
}

public enum ABEvalHarness {
    public static func compare(
        base: any TextGenerator,
        candidate: any TextGenerator,
        problems: [MathProblem],
        dataset: String,
        promptVariant: PromptVariant = .bookDefault,
        sampling: SamplingSpec = .greedy,
        maxNewTokens: Int = 2048
    ) async throws -> ABComparisonReport {
        throw ReasoningKitError.unimplemented(#function)
    }
}

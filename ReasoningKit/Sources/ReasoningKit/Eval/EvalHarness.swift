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
        let startedAt = Date()
        var rows: [EvalRow] = []
        rows.reserveCapacity(problems.count)

        for problem in problems {
            var prompt = PromptTemplates.math(question: problem.problem, variant: promptVariant)
            if cotSuffix { prompt += PromptTemplates.cotSuffix }
            let request = GenerationRequest(
                prompt: prompt, sampling: sampling, maxNewTokens: maxNewTokens)

            let problemStart = Date()
            do {
                let result = try await backend.generate(request)
                let candidate = try AnswerExtraction.extractFinalCandidate(result.text)
                let correct = try Grader.gradeAnswer(
                    modelAnswer: candidate, groundTruth: problem.answer)
                rows.append(EvalRow(
                    uniqueID: problem.uniqueID,
                    verdict: correct ? .correct : .incorrect,
                    extractedAnswer: candidate,
                    tokenCount: result.tokenCount,
                    latency: result.wallTime,
                    responseLength: result.text.count,
                    truncated: result.finishReason == .maxTokens))
            } catch {
                // A per-problem failure is a row, never an aborted run:
                // refusals get their own verdict (plan §6.5), everything else
                // is `.error`. Latency is still the real elapsed time.
                //
                // The full failure record rides along on the row, so a report
                // full of `.error` can be diagnosed after the fact instead of
                // only counted.
                let failure = RunFailure.capture(error, uniqueID: problem.uniqueID)
                rows.append(EvalRow(
                    uniqueID: problem.uniqueID,
                    verdict: failure.category == .refused ? .refused : .error,
                    extractedAnswer: "",
                    tokenCount: nil,
                    latency: Date().timeIntervalSince(problemStart),
                    responseLength: 0,
                    truncated: false,
                    failure: failure))
            }
        }

        let report = try EvalReport.build(
            backend: backend.id,
            promptVariant: promptVariant,
            sampling: sampling,
            dataset: dataset,
            rows: rows,
            startedAt: startedAt,
            finishedAt: Date())
        _ = try EvalReportStore.save(report)
        return report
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
        let harness = EvalHarness()
        // Sequential on purpose: never two sessions hot at once (plan §6.4).
        let baseline = try await harness.run(
            backend: base, problems: problems, dataset: dataset,
            promptVariant: promptVariant, sampling: sampling, maxNewTokens: maxNewTokens)
        let candidateReport = try await harness.run(
            backend: candidate, problems: problems, dataset: dataset,
            promptVariant: promptVariant, sampling: sampling, maxNewTokens: maxNewTokens)

        var verdictDeltas: [String] = []
        var anyDifference = false
        // Rows are positional: both runs iterate `problems` in order.
        for (b, c) in zip(baseline.rows, candidateReport.rows) {
            if b.verdict != c.verdict { verdictDeltas.append(b.uniqueID) }
            // "Behavioral" compares what is observable through text — verdict,
            // extracted answer, response length, truncation — never latency.
            if b.verdict != c.verdict
                || b.extractedAnswer != c.extractedAnswer
                || b.responseLength != c.responseLength
                || b.truncated != c.truncated {
                anyDifference = true
            }
        }
        return ABComparisonReport(
            baseline: baseline,
            candidate: candidateReport,
            verdictDeltas: verdictDeltas,
            anyBehavioralDifference: anyDifference)
    }
}

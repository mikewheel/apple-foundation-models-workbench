import Foundation

/// Configuration for the §5.7 refinement loop. Codable so experiment configs
/// can declare `scorer: .heuristic` (Exercise 5.5).
public struct RefinementConfig: Sendable, Codable, Equatable {
    /// Number of critique→refine rounds after the initial draft.
    public var iterations: Int
    public var scorer: ScorerKind
    /// Reproducibility (ch. 5 amendment, replacing the book's CPU pinning):
    /// greedy when comparing across runs, or fixed seeds when sampling.
    public var sampling: SamplingSpec

    public init(iterations: Int, scorer: ScorerKind, sampling: SamplingSpec = .greedy) {
        self.iterations = iterations
        self.scorer = scorer
        self.sampling = sampling
    }
}

/// One round in the refinement history. The history keeps *rejected*
/// revisions too — that record is the point (Ch05 test 8).
public struct RefinementStep: Sendable, Equatable {
    public var critique: String
    public var revision: String
    public var score: Double
    public var accepted: Bool

    public init(critique: String, revision: String, score: Double, accepted: Bool) {
        self.critique = critique
        self.revision = revision
        self.score = score
        self.accepted = accepted
    }
}

public struct RefinementOutcome: Sendable, Equatable {
    public var finalAnswer: String
    public var draft: String
    public var draftScore: Double
    public var steps: [RefinementStep]

    public init(finalAnswer: String, draft: String, draftScore: Double, steps: [RefinementStep]) {
        self.finalAnswer = finalAnswer
        self.draft = draft
        self.draftScore = draftScore
        self.steps = steps
    }
}

/// Book §5.7: initial answer → critique prompt → refine prompt, iterated,
/// accepting a revision only when its score does not regress. Book accept
/// rule (Listing 5.12, printed p. 174) is `revised_score >= current_score` —
/// ties are accepted. Critiques can be partly wrong yet still steer the fix;
/// the run log keeps per-iteration scores either way.
public struct SelfRefinementRunner: Sendable {
    public var config: RefinementConfig

    public init(config: RefinementConfig) {
        self.config = config
    }

    /// `scorer` is injected (mock-friendly); callers use the heuristic
    /// scorer because `.logprob` is capability-gated and throws here.
    /// Book Listing 5.12 defaults: responses capped at 2048 new tokens,
    /// critiques at 256.
    private static let maxResponseTokens = 2048
    private static let maxCritiqueTokens = 256

    public func run(
        question: String,
        generator: any TextGenerator,
        scorer: any AnswerScorer
    ) async throws -> RefinementOutcome {
        let draft = try await generator.generate(GenerationRequest(
            prompt: PromptTemplates.mathBoxed(question: question),
            sampling: config.sampling,
            maxNewTokens: Self.maxResponseTokens)).text
        let draftScore = try await scorer.score(question: question, answer: draft)

        var current = draft
        var currentScore = draftScore
        var steps: [RefinementStep] = []

        for _ in 0..<config.iterations {
            // Critique and refine always work off the current *accepted* text,
            // so a rejected revision never contaminates later rounds.
            let critique = try await generator.generate(GenerationRequest(
                prompt: PromptTemplates.critique(question: question, draft: current),
                sampling: config.sampling,
                maxNewTokens: Self.maxCritiqueTokens)).text
            let revision = try await generator.generate(GenerationRequest(
                prompt: PromptTemplates.refine(question: question, draft: current, critique: critique),
                sampling: config.sampling,
                maxNewTokens: Self.maxResponseTokens)).text

            // Critiques are never scored — only the revision they produced.
            let revisedScore = try await scorer.score(question: question, answer: revision)
            let accepted = revisedScore >= currentScore // Listing 5.12: ties accepted
            steps.append(RefinementStep(
                critique: critique,
                revision: revision,
                score: revisedScore,
                accepted: accepted))
            if accepted {
                current = revision
                currentScore = revisedScore
            }
        }

        return RefinementOutcome(
            finalAnswer: current,
            draft: draft,
            draftScore: draftScore,
            steps: steps)
    }
}

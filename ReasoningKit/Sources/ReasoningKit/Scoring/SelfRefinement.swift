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

    /// `scorer` is injected (mock-friendly); the Track A runner defaults to
    /// the heuristic scorer upstream because `.logprob` is capability-gated.
    public func run(
        question: String,
        generator: any TextGenerator,
        scorer: any AnswerScorer
    ) async throws -> RefinementOutcome {
        throw ReasoningKitError.unimplemented(#function)
    }
}

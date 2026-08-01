import Foundation

/// Which scorer a caller wants. Requesting `.logprob` on a backend without
/// `.logprobScoring` must throw `CapabilityError.logprobUnsupported` — the
/// Track A / Track B asymmetry is a finding, not a bug (ch. 5 amendment).
public enum ScorerKind: String, Sendable, Codable, Equatable {
    case heuristic
    case logprob
}

/// The pure math under both the ch. 5 scorer and the ch. 8 loss: per-position
/// answer-token logprobs with the off-by-one shift the book emphasizes (and
/// which is easy to botch): score positions `promptLen-1` through `end-1`,
/// predicting tokens `promptLen` through `end`.
public enum TeacherForcedScoring {
    /// `allPositionLogits[i]` are the next-token logits *after* consuming
    /// `tokens[0...i]`. Returns one logprob per answer token, where the
    /// answer occupies `tokens[promptLen...]`.
    public static func answerTokenLogprobs(
        allPositionLogits: [[Double]],
        tokens: [Int],
        promptLength: Int
    ) throws -> [Double] {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Chapter 5's score: length-normalized mean answer logprob.
    public static func meanLogprob(_ perTokenLogprobs: [Double]) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Chapter 6's score: the *sum* (sequence-level; length normalization
    /// would silently rescale the RL learning signal). Ch05 test 4 ties
    /// mean × count == sum on shared synthetic data.
    public static func summedLogprob(_ perTokenLogprobs: [Double]) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Model-confidence scorer (book §5.4): teacher-forced mean answer logprob
/// under a `TokenLevelModel`. Track B only.
public struct LogprobScorer: AnswerScorer {
    public let model: any TokenLevelModel

    public init(model: any TokenLevelModel) {
        self.model = model
    }

    public func score(question: String, answer: String) async throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Capability-gated scorer construction: `.heuristic` works everywhere;
/// `.logprob` requires `.logprobScoring` and a `TokenLevelModel`, otherwise
/// throws `CapabilityError.logprobUnsupported` (Ch05 test 5).
public enum ScorerFactory {
    public static func make(_ kind: ScorerKind, backend: any TextGenerator) throws -> any AnswerScorer {
        throw ReasoningKitError.unimplemented(#function)
    }
}

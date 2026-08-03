import Foundation

/// Anything that can rank candidate answers for a question. Higher is better;
/// absolute values matter less than the ordering (book §5.2).
public protocol AnswerScorer: Sendable {
    func score(question: String, answer: String) async throws -> Double
}

/// Which scorer a caller wants.
///
/// The book has two: the heuristic one (§5.2, text-only) and a
/// model-confidence one (§5.4) that scores an answer by its teacher-forced
/// mean logprob. Only the first is reachable here: the Foundation Models API
/// exposes no per-token probabilities, so `.logprob` has no implementation on
/// this stack and requesting it throws. That refusal is the point — it is the
/// boundary of what Apple's shipped model lets you do, recorded as an
/// executable finding rather than a silent downgrade.
public enum ScorerKind: String, Sendable, Codable, Equatable {
    case heuristic
    case logprob
}

/// Book §5.2's heuristic scorer: tiered extraction bonuses plus a brevity
/// term. Pure Swift, model-free — it works against any backend because it
/// only reads text (it reuses ch. 3 extraction).
///
/// Tiers: a cleanly boxed answer earns `boxedBonus` (2.0); a bare extractable
/// number earns `bareNumberBonus` (1.0); raw full-text earns nothing. The
/// brevity term is `brevityWeight * exp(-len / brevityScale)`. Ch05 test 2
/// pins the ordering semantics: between comparable answers the tier decides;
/// brevity breaks ties within a tier.
public struct HeuristicScorer: AnswerScorer, Sendable {
    public static let boxedBonus = 2.0
    public static let bareNumberBonus = 1.0
    public static let brevityWeight = 1.5
    public static let brevityScale = 500.0

    public init() {}

    public func score(question: String, answer: String) async throws -> Double {
        // `question` is unused: the book's `heuristic_score` takes `prompt`
        // only as an ignored placeholder so scorers stay interchangeable.
        var score = 0.0
        if let box = try AnswerExtraction.lastBoxed(answer), !box.isEmpty {
            score += Self.boxedBonus
        } else if try !AnswerExtraction.extractFinalCandidate(answer, fallback: .numberOnly).isEmpty {
            score += Self.bareNumberBonus
        }
        // Book's third tier (`number_then_full`) carries a 0.0 bonus — a no-op.
        score += Self.brevityWeight * exp(-Double(answer.count) / Self.brevityScale)
        return score
    }
}

/// Capability-gated scorer construction: `.heuristic` works everywhere;
/// `.logprob` requires a backend advertising `.logprobScoring`, which no
/// backend on this stack does, so it throws
/// `CapabilityError.logprobUnsupported` (Ch05 test 5).
public enum ScorerFactory {
    public static func make(_ kind: ScorerKind, backend: any TextGenerator) throws -> any AnswerScorer {
        switch kind {
        case .heuristic:
            return HeuristicScorer()
        case .logprob:
            guard backend.capabilities.contains(.logprobScoring) else {
                throw CapabilityError.logprobUnsupported
            }
            // The gate is a real capability check, not a hardcoded refusal —
            // but no backend on this stack declares `.logprobScoring`, so no
            // logprob scorer implementation exists to hand back either.
            throw ReasoningKitError.unimplemented(#function)
        }
    }
}

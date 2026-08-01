import Foundation

/// Anything that can rank candidate answers for a question. Chapter 5's two
/// implementations: `HeuristicScorer` (text-only, both tracks) and
/// `LogprobScorer` (Track B only). Higher is better; absolute values matter
/// less than the ordering (book §5.2).
public protocol AnswerScorer: Sendable {
    func score(question: String, answer: String) async throws -> Double
}

/// Book §5.2's heuristic scorer: tiered extraction bonuses plus a brevity
/// term. Pure Swift, model-free, works on both tracks (reuses ch. 3
/// extraction).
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
        throw ReasoningKitError.unimplemented(#function)
    }
}

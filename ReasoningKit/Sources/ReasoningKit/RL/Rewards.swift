import Foundation

/// Chapter 6 RLVR rewards. The reward *is* the chapter 3 verifier's verdict —
/// these functions are thin adapters, and the tests test the adapter.
public enum Rewards {
    /// 1.0 iff the rollout's boxed answer grades correct against the ground
    /// truth (per ch. 3 extraction fallback rules), else 0.0.
    public static func correctness(rolloutText: String, groundTruth: String) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    public struct CombinedWeights: Sendable, Equatable {
        public var correctness: Double
        public var format: Double
        public init(correctness: Double, format: Double) {
            self.correctness = correctness
            self.format = format
        }
    }

    /// Exercise 6.1 / chapter 7: `w_c·correctness + w_f·format`, clamped to
    /// `clampedTo`. The book's own combination (appendix B, Ex. 7.2 baseline)
    /// is `rlvr_reward + format_reward_weight * format_reward`, i.e. w_c = 1.
    /// Documented range: with rewards in {0, 1}, the result lies in
    /// [0, w_c + w_f] before clamping.
    public static func combined(
        correctness: Double,
        format: Double,
        weights: CombinedWeights,
        clampedTo range: ClosedRange<Double> = 0.0...2.0
    ) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Chapter 7's explicit `<think>` format reward. Operates on token IDs and
/// the prompt length exactly like the book's `reward_format`: 1.0 iff the
/// *generated* region (`tokenIDs[promptLength...]`) contains `thinkOpen`
/// before `thinkClose`; occurrences inside the prompt don't count.
public enum FormatReward {
    public static func reward(
        tokenIDs: [Int],
        promptLength: Int,
        thinkOpenID: Int = SpecialTokens.thinkOpen,
        thinkCloseID: Int = SpecialTokens.thinkClose
    ) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Exercise 7.2: gate the format reward on a predicate over the rollout.
    /// The book solution's condition is multiplicative gating on correctness
    /// (`format_reward *= rlvr_reward` — appendix B, printed pp. 330–331),
    /// expressed here as the predicate `{ $0.reward == 1.0 }`; the wiring is
    /// generic so other conditions are testable (Ch07 test 7).
    public static func conditionalReward(
        rollout: Rollout,
        promptLength: Int,
        predicate: @Sendable (Rollout) -> Bool,
        thinkOpenID: Int = SpecialTokens.thinkOpen,
        thinkCloseID: Int = SpecialTokens.thinkClose
    ) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

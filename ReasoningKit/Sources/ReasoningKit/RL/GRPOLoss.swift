import Foundation

/// The chapter 6 GRPO loss *value* (deliberately minimal — clipping and KL
/// are chapter 7). The phone computes every quantity in the pipeline except
/// the gradient step (ch. 6 amendment: training runs on the Mac).
public enum GRPO {
    /// Sequence-level logprob of a rollout: the **sum** of per-token answer
    /// logprobs, never the mean — length normalization would silently rescale
    /// the learning signal (Ch06 test 5 pins sum-not-mean).
    public static func sequenceLogprob(perTokenLogprobs: [Double]) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// loss = -mean(advantage_i * seqLogprob_i). Sign convention pinned
    /// forever by Ch06 test 4: advantages [1, -1], seqLogprobs [-5, -20]
    /// → -((1·-5) + (-1·-20))/2 = -7.5 exactly.
    public static func loss(advantages: [Double], sequenceLogprobs: [Double]) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

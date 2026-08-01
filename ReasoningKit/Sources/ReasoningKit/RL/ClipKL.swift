import Foundation

/// Chapter 7's GRPO stabilizers, as pure functions over numbers. These also
/// power the training-run inspector (Swift Charts over Mac CSVs — the parser
/// is the tested unit; UI stays untested).
public enum PolicyMath {
    /// ratio = exp(newLogprob - oldLogprob) over sequence-level logprobs
    /// (book Listing 7.7).
    public static func ratio(newLogprob: Double, oldLogprob: Double) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// The clipped surrogate objective term for one rollout (book Listings
    /// 7.7–7.8): min(ratio·A, clamp(ratio, 1-ε, 1+ε)·A). The loss is the
    /// negated mean of these terms across the group. (The book's demo uses
    /// ε=10.0, DeepSeek-R1's value, and notes PPO-style setups use ~0.1–0.2.)
    public static func clippedObjectiveTerm(advantage: Double, ratio: Double, epsilon: Double) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Plain KL penalty against a frozen reference policy (book Listing 7.9):
    /// κ · mean(logprobs - referenceLogprobs), over per-rollout *summed*
    /// sequence logprobs. κ=0 disables. Direction is current-minus-reference;
    /// the book calls this "a simplified sampled surrogate rather than an
    /// exact KL estimate" and notes many current math-RLVR recipes drop KL
    /// entirely. Book default κ=0.02; typical range 0.001–0.05.
    public static func klPenalty(
        logprobs: [Double],
        referenceLogprobs: [Double],
        kappa: Double
    ) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Importance-weighted variant (book sidebar, printed pp. 255–256,
    /// attributed to DeepSeek-V3.2):
    /// κ · mean(exp(newLogprobs - oldLogprobs) · (newLogprobs - referenceLogprobs)).
    /// The weight is new-over-old, not new-over-ref. (The book's printed
    /// snippet has an unbalanced parenthesis; this is the intended
    /// expression — noted in DIVERGENCES.md as a book erratum.)
    public static func importanceWeightedKLPenalty(
        newLogprobs: [Double],
        oldLogprobs: [Double],
        referenceLogprobs: [Double],
        kappa: Double
    ) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

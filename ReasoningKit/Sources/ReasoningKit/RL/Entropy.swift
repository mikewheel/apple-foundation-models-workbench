import Foundation

/// Next-token policy entropy (chapter 7 metrics). Live per-step entropy over
/// `CoreAIDecoder` logits during generation is a genuinely on-device
/// capability Track A can never offer (ch. 7 amendment).
public enum PolicyEntropy {
    /// Shannon entropy in nats: -Σ p·ln(p), with 0·ln(0) = 0.
    /// Bounds: uniform over V → ln(V); one-hot → 0 (Ch07 test 3).
    public static func entropy(probabilities: [Double]) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Convenience: softmax then entropy, straight off raw logits.
    public static func entropy(logits: [Double]) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}

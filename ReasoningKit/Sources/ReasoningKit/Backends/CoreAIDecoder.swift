import Foundation

/// The book's from-scratch autoregressive loop (§2.6), restated for a stateful
/// exported graph: prefill once, then single-token `decodeStep`s against the
/// KV state the graph owns. The KV cache is not an optimization we add — the
/// exported iOS graph *is* stateful — so cache correctness is tested as
/// prefill-equivalence (Ch02 test 4), plus throughput measurement.
public enum DecodingLoop {
    /// Greedy/sampled generation over any `TokenLevelModel` (real or mock).
    /// Stops at the tokenizer's EOS or after `maxNewTokens`, whichever first
    /// (Ch02 tests 5–6). Returns only the newly generated token IDs.
    ///
    /// Sampling: `.greedy` takes argmax of each step's logits; `.sampled`
    /// applies temperature → softmax → optional top-p → seeded multinomial
    /// draw using the chapter-4 samplers (never `SystemRandomNumberGenerator`
    /// in tests).
    public static func generate(
        model: any TokenLevelModel,
        prompt: [Int],
        maxNewTokens: Int,
        sampling: SamplingSpec = .greedy
    ) async throws -> [Int] {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Streaming variant: yields one `.token` event per generated token as it
    /// is decoded (Ch02 test 7), then `.completed` with populated stats
    /// (wallTime, tokensPerSecond — Ch02 test 8).
    public static func stream(
        model: any TokenLevelModel,
        prompt: [Int],
        maxNewTokens: Int,
        sampling: SamplingSpec = .greedy
    ) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ReasoningKitError.unimplemented("DecodingLoop.stream"))
        }
    }

    /// Per-step next-token policy entropy trace during decode (ch. 7
    /// amendment) — a capability Track A can never offer. Entropy values are
    /// attached to the run log for base-vs-RLVR-vs-distilled figures.
    public static func generateWithEntropyTrace(
        model: any TokenLevelModel,
        prompt: [Int],
        maxNewTokens: Int,
        sampling: SamplingSpec = .greedy
    ) async throws -> (tokens: [Int], entropyTrace: [Double]) {
        throw ReasoningKitError.unimplemented(#function)
    }
}

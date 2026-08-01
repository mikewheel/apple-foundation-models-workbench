import Foundation

/// Metadata read from an exported .aimodel / .llmasset bundle. Ch01 test 4
/// checks `prefill` logits against `vocabSize` from here; appendix C's
/// "know your model's anatomy" becomes asserting these values.
public struct CoreAIBundleMetadata: Sendable, Equatable, Codable {
    public var vocabSize: Int
    /// Fixed at export time for iOS bundles (plan: 4096).
    public var contextLength: Int
    /// "base" or "reasoning" — which tokenizer/checkpoint variant this is.
    public var variant: String
    public var quantization: String?

    public init(vocabSize: Int, contextLength: Int, variant: String, quantization: String? = nil) {
        self.vocabSize = vocabSize
        self.contextLength = contextLength
        self.variant = variant
        self.quantization = quantization
    }
}

/// Track B: the exported open-weights model (Qwen3-0.6B — the same model the
/// book uses), driven step-by-step from Swift. Logits are ours; sampling is
/// ours; the KV cache is a stateful graph we own; checkpoints are swappable.
///
/// TODO(R2): implement against the real `apple/coreai-models` Swift package
/// (product `CoreAILM`, target `CoreAILanguageModels` — note it requires the
/// iOS 27 / macOS 27 SDK). Consult the `coreai-skills` plugin
/// (`working-with-coreai`, `model-authoring`) before writing this code; treat
/// this stub's *shape* as the spec, never invent Core AI symbol names.
public actor CoreAIBackend: TokenLevelModel {
    public nonisolated let id: BackendID
    public nonisolated var capabilities: BackendCapabilities { BackendRegistry.capabilities(for: id) }
    public nonisolated let tokenizer: any ReasoningTokenizer
    public nonisolated let metadata: CoreAIBundleMetadata

    /// Loads an exported bundle. Resolve `bundleURL` through
    /// `ModelStore.url(for:)` so missing artifacts fail with the export hint.
    public init(bundleURL: URL, id: BackendID = .coreAI_qwen3_0_6b_base) throws {
        self.id = id
        self.tokenizer = UnimplementedTokenizer()
        self.metadata = CoreAIBundleMetadata(vocabSize: 0, contextLength: 0, variant: "unloaded")
        throw ReasoningKitError.unimplemented(#function)
    }

    public nonisolated func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        throw ReasoningKitError.unimplemented(#function)
    }

    public nonisolated func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ReasoningKitError.unimplemented("CoreAIBackend.stream"))
        }
    }

    public func prefill(_ tokens: [Int]) async throws -> Logits {
        throw ReasoningKitError.unimplemented(#function)
    }

    public func decodeStep(_ token: Int) async throws -> Logits {
        throw ReasoningKitError.unimplemented(#function)
    }

    public func resetState() async {
        // No state yet. The protocol signature is non-throwing, so this
        // cannot signal "unimplemented" like the other stubs (R3 exception):
        // it MUST be implemented in the same change as `init(bundleURL:)` —
        // once loading works, a silent no-op here would corrupt every
        // prefill-equivalence and multi-run test through stale KV state.
        // TODO(R2): reset the stateful decoder graph when init lands.
    }

    public func answerTokenLogprobs(prompt: [Int], answer: [Int]) async throws -> [Double] {
        // Implementation note (ch. 5 amendment): one teacher-forced pass over
        // prompt+answer if the exported graph returns all-position logits in
        // prefill; otherwise decode-step through the answer tokens and read
        // each step's distribution. Which path applies is an R2 check against
        // the real package API.
        throw ReasoningKitError.unimplemented(#function)
    }
}

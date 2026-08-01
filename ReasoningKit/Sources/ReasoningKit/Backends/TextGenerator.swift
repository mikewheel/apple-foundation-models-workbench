import Foundation

// The one architectural decision (plan §1): every technique in the book either
// needs logits or only text. Two backends live behind one protocol; the
// token-level sub-protocol exists only where the model is actually ours.

/// Identity of a concrete backend. New RLVR / distilled checkpoints get new
/// cases as they are exported (ch. 6/8).
public enum BackendID: String, Codable, Sendable, CaseIterable, Hashable {
    case appleFM
    case coreAI_qwen3_0_6b_base
    case coreAI_qwen3_0_6b_reasoning
    /// A Mac-trained RLVR checkpoint exported back to the device (ch. 6
    /// amendment (c)); the concrete step number lives in the artifact name.
    case coreAI_qwen3_0_6b_rlvr
    /// The chapter 8 distilled student checkpoint — the project's
    /// definition-of-done artifact (milestone tests 8.9/8.10).
    case coreAI_qwen3_0_6b_distilled
}

/// What a backend can honestly do. `BackendRegistry` pins these per backend;
/// Ch01's `registryDeclaresHonestCapabilities` test makes changing them a
/// deliberate act.
public struct BackendCapabilities: OptionSet, Sendable, Codable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Temperature / top-k / top-p knobs exist (even if their internals are hidden).
    public static let sampledDecoding = Self(rawValue: 1 << 0)
    public static let seededSampling  = Self(rawValue: 1 << 1)
    /// Raw next-token scores.
    public static let logits          = Self(rawValue: 1 << 2)
    /// Teacher-forced scoring of (prompt, answer).
    public static let logprobScoring  = Self(rawValue: 1 << 3)
    /// Token IDs in/out.
    public static let tokenAccess     = Self(rawValue: 1 << 4)
    /// Can load alternate checkpoints.
    public static let swappableWeights = Self(rawValue: 1 << 5)

    /// Everything Track B (Core AI, weights-in-hand) offers.
    public static let full: Self = [
        .sampledDecoding, .seededSampling, .logits,
        .logprobScoring, .tokenAccess, .swappableWeights,
    ]
}

/// Declared capabilities per backend. This is spec-as-data from plan §1's
/// capability matrix, not inference: Track A (Apple Foundation Models) exposes
/// sampling knobs and seeds through `GenerationOptions` but never logits,
/// logprobs, tokens, or weights. If Apple ever exposes logprobs, changing this
/// table (and the Ch01 pin test) is a deliberate act.
public enum BackendRegistry {
    public static let all: [BackendID: BackendCapabilities] = [
        .appleFM: [.sampledDecoding, .seededSampling],
        .coreAI_qwen3_0_6b_base: .full,
        .coreAI_qwen3_0_6b_reasoning: .full,
        .coreAI_qwen3_0_6b_rlvr: .full,
        .coreAI_qwen3_0_6b_distilled: .full,
    ]

    public static func capabilities(for id: BackendID) -> BackendCapabilities {
        all[id] ?? []
    }
}

/// Mapped availability of a backend on this machine. For Track A this mirrors
/// `SystemLanguageModel.default.availability` (Ch01 test 1); for Track B it is
/// artifact presence + loadability.
public enum BackendStatus: Sendable, Equatable {
    case available
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case other(String)
}

/// How the next token is chosen. Chapter 3 onward, every experiment is also a
/// measurement, so the *resolved* spec used for a run always travels with its
/// `GenerationResult`.
public struct SamplingSpec: Sendable, Equatable, Codable {
    public enum Mode: Sendable, Equatable, Codable {
        case greedy
        /// Book ch. 4: temperature rescaling + optional top-p (nucleus) filter.
        /// `topP == nil` means no nucleus filter (sample the full distribution).
        case sampled(temperature: Double, topP: Double?)
    }

    public var mode: Mode
    /// Seed for the multinomial draw. Track B: seeds our own SplitMix64 RNG.
    /// Track A: passed through `GenerationOptions`' seeded sampling modes.
    public var seed: UInt64?

    public init(mode: Mode, seed: UInt64? = nil) {
        self.mode = mode
        self.seed = seed
    }

    public static let greedy = SamplingSpec(mode: .greedy)

    public static func sampled(temperature: Double, topP: Double? = nil, seed: UInt64? = nil) -> SamplingSpec {
        SamplingSpec(mode: .sampled(temperature: temperature, topP: topP), seed: seed)
    }

    public var isGreedy: Bool {
        if case .greedy = mode { return true }
        return false
    }
}

/// A single generation request. `prompt` is the final rendered string — prompt
/// *templating* (book §3.9) happens upstream in `PromptTemplates`.
public struct GenerationRequest: Sendable, Equatable {
    public var prompt: String
    public var sampling: SamplingSpec
    /// Cap on newly generated tokens. `nil` = backend default. The book caps
    /// generation at 2048 new tokens for evals (plan §6.2: overflow must
    /// truncate-and-mark, never crash).
    public var maxNewTokens: Int?

    public init(prompt: String, sampling: SamplingSpec = .greedy, maxNewTokens: Int? = nil) {
        self.prompt = prompt
        self.sampling = sampling
        self.maxNewTokens = maxNewTokens
    }
}

/// Why generation stopped. `refused` exists because the system model can
/// decline in ways the open model won't (plan §6.5) — evals must record that
/// as its own category, not as "wrong".
public enum FinishReason: String, Sendable, Codable, Equatable {
    case endOfSequence
    case maxTokens
    case refused
    case other
}

/// The universal result envelope (plan §1): every run carries its text, its
/// cost, and the sampling spec that produced it.
public struct GenerationResult: Sendable, Equatable {
    public var text: String
    /// Track B: exact generated-token count. Track A: estimate or nil (tokens
    /// are hidden behind the API — that asymmetry is reported, not papered over).
    public var tokenCount: Int?
    public var wallTime: TimeInterval
    public var tokensPerSecond: Double?
    /// The resolved spec actually used.
    public var sampling: SamplingSpec
    public var backend: BackendID
    public var finishReason: FinishReason?

    public init(
        text: String,
        tokenCount: Int?,
        wallTime: TimeInterval,
        tokensPerSecond: Double?,
        sampling: SamplingSpec,
        backend: BackendID,
        finishReason: FinishReason? = nil
    ) {
        self.text = text
        self.tokenCount = tokenCount
        self.wallTime = wallTime
        self.tokensPerSecond = tokensPerSecond
        self.sampling = sampling
        self.backend = backend
        self.finishReason = finishReason
    }
}

/// Streaming events. Ch02's `streamYieldsIncrementally` asserts one `.token`
/// event per generated token on Track B; `.completed` carries the final stats.
public enum GenerationEvent: Sendable {
    /// `id` is the token ID where the backend knows it (Track B); Track A only
    /// has text deltas.
    case token(id: Int?, text: String)
    case completed(GenerationResult)
}

/// The last-position next-token scores from a forward pass. Values are Double
/// on the Swift side regardless of the on-device compute precision; parity
/// tests compare against Mac goldens with stated tolerances, never bf16 PyTorch.
public struct Logits: Sendable, Equatable {
    public var values: [Double]

    public init(_ values: [Double]) {
        self.values = values
    }

    public var count: Int { values.count }

    /// Book §2.6: "one forward pass, take the last row, argmax".
    public func argmax() -> Int {
        var best = 0
        for i in values.indices where values[i] > values[best] { best = i }
        return best
    }
}

/// Both tracks conform. Text in, text out, honest capabilities.
public protocol TextGenerator: Sendable {
    var id: BackendID { get }
    var capabilities: BackendCapabilities { get }
    func generate(_ req: GenerationRequest) async throws -> GenerationResult
    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
}

/// Track B only. This is where the book's from-scratch work lives: the KV
/// cache is a stateful graph we own, logits are ours, sampling is ours.
public protocol TokenLevelModel: TextGenerator {
    var tokenizer: any ReasoningTokenizer { get }
    /// Run the prompt through the model; returns last-position logits and
    /// leaves the internal KV state positioned after `tokens`.
    func prefill(_ tokens: [Int]) async throws -> Logits
    /// One autoregressive step against the internal KV state.
    func decodeStep(_ token: Int) async throws -> Logits
    func resetState() async
    /// Teacher-forced: per-position logprobs of `answer` tokens given `prompt`
    /// tokens. The off-by-one shift (positions promptLen-1 … end-1 predict
    /// tokens promptLen … end) lives behind this API — see ch. 5.
    func answerTokenLogprobs(prompt: [Int], answer: [Int]) async throws -> [Double]
}

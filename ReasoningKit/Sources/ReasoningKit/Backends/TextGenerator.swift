import Foundation

// The dividing line that shapes this package (plan §1): every technique in the
// book either needs logits or only text. This scope keeps the text-only half —
// what Apple's built-in on-device model can actually be driven to do — behind
// one protocol, with the absent capabilities named rather than ignored.

/// Identity of a concrete backend. One entry today: Apple's built-in
/// on-device model. The enum stays because every result, report, and baseline
/// records which model produced it.
public enum BackendID: String, Codable, Sendable, CaseIterable, Hashable {
    case appleFM
}

/// What a backend can honestly do.
///
/// Four of these six options are declared by nothing on this stack — that is
/// their job. The Foundation Models API gives you prompts, sampling knobs, and
/// text; it does not give you logits, per-token logprobs, token IDs, or the
/// weights. Naming those absences in the type system is what lets the eval
/// harness and scorer factory refuse an impossible request instead of quietly
/// substituting something weaker. Ch01's `registryDeclaresHonestCapabilities`
/// makes changing this table a deliberate act.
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

}

/// Declared capabilities per backend — spec-as-data, not inference: Apple
/// Foundation Models exposes sampling knobs and seeds through
/// `GenerationOptions` but never logits, logprobs, tokens, or weights. If
/// Apple later exposes any of them, changing this table (and the Ch01 pin
/// test) is a deliberate act.
public enum BackendRegistry {
    public static let all: [BackendID: BackendCapabilities] = [
        .appleFM: [.sampledDecoding, .seededSampling],
    ]

    public static func capabilities(for id: BackendID) -> BackendCapabilities {
        all[id] ?? []
    }
}

/// Mapped availability of a backend on this machine — mirrors
/// `SystemLanguageModel.default.availability` (Ch01 test 1).
public enum BackendStatus: Sendable, Equatable {
    case available
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case other(String)
}

/// How the next token is chosen — as requested through `GenerationOptions`.
/// The knobs are Apple's; their semantics can be characterized behaviorally
/// but never inspected. Chapter 3 onward every experiment is also a
/// measurement, so the *resolved* spec always travels with its result.
public struct SamplingSpec: Sendable, Equatable, Codable {
    public enum Mode: Sendable, Equatable, Codable {
        case greedy
        /// Book ch. 4: temperature + optional top-p (nucleus) threshold.
        /// `topP == nil` means no explicit nucleus threshold.
        case sampled(temperature: Double, topP: Double?)
    }

    public var mode: Mode
    /// Passed through `GenerationOptions`' seeded sampling modes. Seeds are
    /// the one reproducibility handle Foundation Models does give us.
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
/// decline or rate-limit on inputs a raw open-weights model would simply
/// answer (plan §6.5) — evals must record that as its own category, never as
/// "wrong", or guardrail hits silently become accuracy losses.
public enum FinishReason: String, Sendable, Codable, Equatable {
    case endOfSequence
    case maxTokens
    case refused
    case other
}

/// The universal result envelope: every run carries its text, its cost, and
/// the sampling spec that produced it.
public struct GenerationResult: Sendable, Equatable {
    public var text: String
    /// Always nil on Foundation Models: tokens are hidden behind the API.
    /// The field stays so response cost is representable and the asymmetry is
    /// reported rather than papered over (`EvalRow.responseLength` in
    /// characters is the measurable stand-in).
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

/// Streaming events. `.delta` carries the newly generated text since the last
/// event — Foundation Models streams cumulative snapshots and exposes no token
/// IDs, so text is all there is. `.completed` carries the final stats.
public enum GenerationEvent: Sendable {
    case delta(String)
    case completed(GenerationResult)
}

/// Text in, text out, honest capabilities.
public protocol TextGenerator: Sendable {
    var id: BackendID { get }
    var capabilities: BackendCapabilities { get }
    func generate(_ req: GenerationRequest) async throws -> GenerationResult
    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
}

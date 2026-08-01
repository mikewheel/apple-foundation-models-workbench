import Foundation

/// One sampled rollout for a training problem.
public struct Rollout: Sendable, Equatable {
    public var text: String
    public var tokenIDs: [Int]
    /// Number of *generated* tokens (excludes the prompt).
    public var generatedLength: Int
    /// Correctness reward, once computed (1.0 / 0.0).
    public var reward: Double?
    public var extractedAnswer: String?
    public var seed: UInt64

    public init(
        text: String,
        tokenIDs: [Int],
        generatedLength: Int,
        reward: Double? = nil,
        extractedAnswer: String? = nil,
        seed: UInt64
    ) {
        self.text = text
        self.tokenIDs = tokenIDs
        self.generatedLength = generatedLength
        self.reward = reward
        self.extractedAnswer = extractedAnswer
        self.seed = seed
    }
}

/// Samples G rollouts per training example on-device using the chapter 4
/// samplers — rollout collection + reward computation runs on the iPhone even
/// though the weight update does not (ch. 6 amendment).
///
/// Per-rollout seeds follow `baseSeed + i + 1`. DIVERGENCE D-005: chapter 6's
/// own code seeds torch globally once per run; the explicit per-rollout rule
/// is chapter 4's (Listing 4.17). We reuse it here because our RNG is
/// per-draw seeded, not global state — recorded in DIVERGENCES.md.
public struct RolloutSampler: Sendable {
    /// Book defaults: G=2–4, max_new_tokens=256, temperature+top-p sampling.
    public var groupSize: Int
    public var sampling: SamplingSpec
    public var baseSeed: UInt64
    public var maxNewTokens: Int

    public init(groupSize: Int, sampling: SamplingSpec, baseSeed: UInt64, maxNewTokens: Int = 256) {
        self.groupSize = groupSize
        self.sampling = sampling
        self.baseSeed = baseSeed
        self.maxNewTokens = maxNewTokens
    }

    public func sample(problem: MathProblem, model: any TokenLevelModel) async throws -> [Rollout] {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// The same result-bundle shape as the book's single-step GRPO function:
/// loss value, rewards, and per-sample metadata. No optimizer — value only.
public struct GRPOStageResult: Sendable, Equatable {
    public var loss: Double
    public var rewards: [Double]
    public var advantages: [Double]
    public var sequenceLogprobs: [Double]
    public var rollouts: [Rollout]

    public init(loss: Double, rewards: [Double], advantages: [Double], sequenceLogprobs: [Double], rollouts: [Rollout]) {
        self.loss = loss
        self.rewards = rewards
        self.advantages = advantages
        self.sequenceLogprobs = sequenceLogprobs
        self.rollouts = rollouts
    }
}

/// Full stage pass on one problem: rollouts → rewards → advantages →
/// sequence logprobs → loss value (Ch06 test 8, on-device).
public enum GRPOStage {
    public static func computeLoss(
        problem: MathProblem,
        model: any TokenLevelModel,
        groupSize: Int,
        sampling: SamplingSpec,
        baseSeed: UInt64,
        maxNewTokens: Int = 256
    ) async throws -> GRPOStageResult {
        throw ReasoningKitError.unimplemented(#function)
    }
}

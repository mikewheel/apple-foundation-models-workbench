import Foundation

/// Deterministic, seedable RNG owned by us — tests never use
/// `SystemRandomNumberGenerator` (ch. 4 amendment). SplitMix64 is
/// infrastructure, not book logic, so it ships implemented.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Chapter 4's from-scratch sampling stack, as pure functions over raw logits
/// (Track B owns the mechanism; Track A only exposes knobs).
public enum Samplers {
    /// Numerically stable softmax (max-subtracted). Must survive 1e4-scale
    /// logits with no NaN/Inf and sum to 1 ± 1e-9 (Ch04 test 1).
    public static func softmax(_ logits: [Double]) throws -> [Double] {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Temperature rescaling of logits (divide by T). T < 1 sharpens,
    /// T > 1 flattens (Ch04 test 2 checks the entropy ordering).
    public static func scaled(_ logits: [Double], temperature: Double) throws -> [Double] {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Top-p (nucleus) filter over a probability distribution, book §4.5
    /// semantics: sort descending, keep the minimal prefix whose cumulative
    /// probability reaches `p` — the boundary token that crosses `p` is
    /// *included* — then renormalize. Returns a full-size distribution with
    /// zeros outside the nucleus. Tie handling must be defined and asserted
    /// by the implementation's tests (Ch04 test 5).
    public static func topP(_ probabilities: [Double], p: Double) throws -> [Double] {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Argmax over raw logits — the greedy path's reference (implemented:
    /// trivial utility, mirrors `Logits.argmax`).
    public static func argmax(_ logits: [Double]) -> Int {
        var best = 0
        for i in logits.indices where logits[i] > logits[best] { best = i }
        return best
    }
}

/// Seeded multinomial draw over a probability distribution (book §4.4).
public struct MultinomialSampler: Sendable {
    public var rng: SplitMix64

    public init(seed: UInt64) {
        self.rng = SplitMix64(seed: seed)
    }

    /// One categorical draw. Determinism contract: same seed → identical draw
    /// sequence; calibration contract: empirical frequencies within ±0.02 of
    /// the distribution over 10,000 draws (Ch04 test 4).
    public mutating func sample(_ probabilities: [Double]) throws -> Int {
        throw ReasoningKitError.unimplemented(#function)
    }
}

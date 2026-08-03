import Foundation

/// Tie handling for the majority vote. String-raw so Codable comes from the
/// stdlib's RawRepresentable witnesses (Comparison.swift declares the
/// conformance; house style per ScorerKind/PromptVariant).
public enum Tiebreak: String, Sendable, Equatable {
    /// Book default (`self_consistency_vote`): a tie among the most frequent
    /// answers → no answer (nil winner).
    case none
    /// Exercise 4.3: ties resolve to the first member of the most frequent
    /// group *in sample order* (answers [13, 15, 13, 15, 16] → 13; book
    /// appendix B, printed p. 321).
    case firstAppearance
}

public struct VoteOutcome: Sendable, Equatable {
    /// Winning vote key, or nil on an unbroken tie.
    public var winner: String?
    /// Vote counts per key.
    public var counts: [String: Int]

    public init(winner: String?, counts: [String: Int]) {
        self.winner = winner
        self.counts = counts
    }
}

/// Chapter 4 majority voting.
public enum MajorityVote {
    /// The key answers are pooled under. DIVERGENCE D-001: the book votes on
    /// raw extracted strings; we vote on `normalize(extract(answer))` so
    /// `14/3` and `\frac{14}{3}` pool together — a deliberate, logged
    /// divergence that strictly reduces spurious ties (see docs/divergences.md).
    ///
    /// The extract step here takes a `\boxed{…}` when present but never runs
    /// the bare-number fallback: the input is an answer candidate (typically
    /// already through `extractFinalCandidate`), and re-running that fallback
    /// would shred LaTeX fractions (`\frac{14}{3}` → `3`) — defeating the
    /// pooling this key exists for.
    public static func voteKey(_ rawAnswer: String) throws -> String {
        let candidate = try AnswerExtraction.lastBoxed(rawAnswer) ?? rawAnswer
        return try Normalization.normalizeText(candidate)
    }

    /// Majority vote over pre-computed vote keys, in sample order.
    public static func winner(_ keys: [String], tiebreak: Tiebreak = .none) throws -> VoteOutcome {
        var counts: [String: Int] = [:]
        var firstIndex: [String: Int] = [:]
        for (i, key) in keys.enumerated() {
            counts[key, default: 0] += 1
            if firstIndex[key] == nil { firstIndex[key] = i }
        }
        guard let topCount = counts.values.max() else {
            return VoteOutcome(winner: nil, counts: [:])
        }
        let leaders = counts.filter { $0.value == topCount }.keys
        if leaders.count == 1 {
            return VoteOutcome(winner: leaders.first, counts: counts)
        }
        switch tiebreak {
        case .none:
            // Book `self_consistency_vote`: tie among the most frequent → nil.
            return VoteOutcome(winner: nil, counts: counts)
        case .firstAppearance:
            let winner = leaders.min { firstIndex[$0]! < firstIndex[$1]! }
            return VoteOutcome(winner: winner, counts: counts)
        }
    }
}

/// One sampled answer within a self-consistency round.
public struct SelfConsistencySample: Sendable, Equatable {
    public var text: String
    public var extracted: String
    public var voteKey: String
    /// The seed actually used for this sample (book rule: `seed + i + 1`,
    /// Listing 4.17 — re-runnable rounds). The tests verify distinct seeds
    /// were genuinely passed through to the API.
    public var seed: UInt64?

    public init(text: String, extracted: String, voteKey: String, seed: UInt64?) {
        self.text = text
        self.extracted = extracted
        self.voteKey = voteKey
        self.seed = seed
    }
}

public struct SelfConsistencyResult: Sendable, Equatable {
    public var samples: [SelfConsistencySample]
    public var counts: [String: Int]
    public var winner: String?
    /// How many generations were actually requested — Exercise 4.4's early
    /// stop makes this smaller than k once a key exceeds k/2.
    public var generationsRequested: Int

    public init(samples: [SelfConsistencySample], counts: [String: Int], winner: String?, generationsRequested: Int) {
        self.samples = samples
        self.counts = counts
        self.winner = winner
        self.generationsRequested = generationsRequested
    }
}

public struct SelfConsistencyConfig: Sendable, Equatable {
    /// Book defaults (Listing 4.17): k=10, T=0.8, p=0.9.
    public var k: Int
    public var temperature: Double
    public var topP: Double
    public var baseSeed: UInt64
    public var tiebreak: Tiebreak
    /// Exercise 4.4: stop sampling once one answer holds a strict majority
    /// (> k/2) — remaining samples cannot change the winner.
    public var earlyStopOnMajority: Bool
    public var maxNewTokens: Int

    public init(
        k: Int,
        temperature: Double = 0.8,
        topP: Double = 0.9,
        baseSeed: UInt64 = 0,
        tiebreak: Tiebreak = .none,
        earlyStopOnMajority: Bool = false,
        maxNewTokens: Int = 2048
    ) {
        self.k = k
        self.temperature = temperature
        self.topP = topP
        self.baseSeed = baseSeed
        self.tiebreak = tiebreak
        self.earlyStopOnMajority = earlyStopOnMajority
        self.maxNewTokens = maxNewTokens
    }
}

/// Sample k answers, extract, vote (book §4.6). The procedure is entirely
/// ours; only the sampling mechanism underneath is Apple's.
public struct SelfConsistencyRunner: Sendable {
    public var config: SelfConsistencyConfig

    public init(config: SelfConsistencyConfig) {
        self.config = config
    }

    /// `tiebreakScorer` (Exercise 5.1): when the vote ties and a scorer
    /// is provided, the tie among tied keys resolves by best score instead of
    /// the configured `Tiebreak`. Each tied key is scored once, on the FULL
    /// text of its first sample, in first-appearance order.
    public func run(
        question: String,
        generator: any TextGenerator,
        tiebreakScorer: (any AnswerScorer)? = nil
    ) async throws -> SelfConsistencyResult {
        let prompt = PromptTemplates.mathBoxed(question: question)
        var samples: [SelfConsistencySample] = []
        var counts: [String: Int] = [:]

        for i in 0..<config.k {
            // Sampling k answers is the long pole; without this a cancelled
            // run keeps issuing requests until the whole group is done.
            try Task.checkCancellation()
            // Book seed rule (Listing 4.17): seed + i + 1, per sample.
            let seed = config.baseSeed + UInt64(i) + 1
            let result = try await generator.generate(GenerationRequest(
                prompt: prompt,
                sampling: .sampled(temperature: config.temperature, topP: config.topP, seed: seed),
                maxNewTokens: config.maxNewTokens))

            let extracted = try AnswerExtraction.extractFinalCandidate(result.text)
            let key = try MajorityVote.voteKey(extracted)
            samples.append(SelfConsistencySample(
                text: result.text, extracted: extracted, voteKey: key, seed: seed))
            counts[key, default: 0] += 1

            // Exercise 4.4: a strict majority (> k/2) is unassailable — the
            // remaining samples cannot change the winner.
            if config.earlyStopOnMajority, counts[key]! * 2 > config.k {
                break
            }
        }

        let keys = samples.map(\.voteKey)
        let outcome = try MajorityVote.winner(keys, tiebreak: config.tiebreak)
        var winner = outcome.winner

        // Exercise 5.1: a scorer, when provided, outranks the configured
        // Tiebreak on genuine vote ties.
        if let scorer = tiebreakScorer {
            let topCount = counts.values.max() ?? 0
            var seen = Set<String>()
            let tiedKeys = keys.filter { seen.insert($0).inserted && counts[$0] == topCount }
            if tiedKeys.count > 1 {
                var best: (key: String, score: Double)? = nil
                for key in tiedKeys {
                    guard let sample = samples.first(where: { $0.voteKey == key }) else { continue }
                    let score = try await scorer.score(question: question, answer: sample.text)
                    if best == nil || score > best!.score {
                        best = (key, score)
                    }
                }
                winner = best?.key ?? winner
            }
        }

        return SelfConsistencyResult(
            samples: samples,
            counts: counts,
            winner: winner,
            generationsRequested: samples.count)
    }
}

/// Exercise 5.2: generate N candidates, return the one with the highest score
/// under the given scorer. Score ties keep the earliest candidate.
public enum BestOfN {
    public static func select(
        candidates: [String],
        question: String,
        scorer: any AnswerScorer
    ) async throws -> (index: Int, score: Double) {
        guard !candidates.isEmpty else {
            throw ReasoningKitError.invalidInput("BestOfN.select requires at least one candidate")
        }
        var best = (index: 0, score: try await scorer.score(question: question, answer: candidates[0]))
        for (i, candidate) in candidates.enumerated().dropFirst() {
            let score = try await scorer.score(question: question, answer: candidate)
            if score > best.score {
                best = (i, score)
            }
        }
        return best
    }
}

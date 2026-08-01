import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 7 — Improving GRPO for reinforcement learning (book pp. 225–266).
///
/// Covers the chapter's stabilizers as pure math (clipped policy ratios,
/// KL penalties, policy entropy), the explicit `<think>` format reward over
/// token IDs (Exercises 7.1 / 7.2), the live-entropy decode amendment, and
/// the training-metrics CSV parser behind the run inspector.
/// Plan: REASONING_MODEL_TDD_PLAN.md, "Chapter 7" failing tests 1–8.
@Suite("Chapter 7 — GRPO improvements")
struct Ch07_GRPOImprovementsTests {

    // MARK: - Test 1

    /// Plan Ch07 test 1. Book Listings 7.7–7.8: ratio = exp(new − old);
    /// objective term = min(ratio·A, clamp(ratio, 1−ε, 1+ε)·A); the loss is
    /// the negated mean of these terms. The book's demo uses ε=10.0
    /// (DeepSeek-R1's value): a ratio of e³ ≈ 20.0855 clips to 11.0.
    @Test(.tags(.unit))
    func policyRatioAndClipRule() throws {
        // ratio = exp(newLogprob − oldLogprob) over sequence-level logprobs.
        let ratio = try PolicyMath.ratio(newLogprob: -2, oldLogprob: -5)
        #expect(abs(ratio - exp(3.0)) < 1e-9, "ratio(-2, -5) must be exp(3)")

        struct ClipCase {
            let label: String
            let advantage: Double
            let ratio: Double
            let epsilon: Double
            let expected: Double
        }

        let cases: [ClipCase] = [
            ClipCase(label: "A=+1, ratio=1.5, eps=0.2 -> clip binds at 1.2",
                     advantage: 1.0, ratio: 1.5, epsilon: 0.2, expected: 1.2),
            ClipCase(label: "A=-1, ratio=0.5, eps=0.2 -> min picks clipped -0.8 over unclipped -0.5",
                     advantage: -1.0, ratio: 0.5, epsilon: 0.2, expected: -0.8),
            ClipCase(label: "A=+1, ratio=0.5, eps=0.2 -> min picks unclipped 0.5",
                     advantage: 1.0, ratio: 0.5, epsilon: 0.2, expected: 0.5),
            ClipCase(label: "A=-1, ratio=1.5, eps=0.2 -> min picks unclipped -1.5",
                     advantage: -1.0, ratio: 1.5, epsilon: 0.2, expected: -1.5),
            ClipCase(label: "book demo: A=+1, ratio=e^3, eps=10.0 -> clipped to 11.0",
                     advantage: 1.0, ratio: 20.085536923187668, epsilon: 10.0, expected: 11.0),
        ]

        for c in cases {
            let term = try PolicyMath.clippedObjectiveTerm(
                advantage: c.advantage, ratio: c.ratio, epsilon: c.epsilon)
            #expect(abs(term - c.expected) < 1e-12, "\(c.label)")
        }
    }

    // MARK: - Test 2

    /// Plan Ch07 test 2. Plain KL (book Listing 7.9):
    /// `kl = κ · mean(logps − ref_logps)` over per-rollout *summed* sequence
    /// logprobs; direction is current-minus-reference (the book's "simplified
    /// sampled surrogate"); κ=0 disables (default κ=0.02, typical 0.001–0.05).
    ///
    /// Importance-weighted variant (sidebar, printed pp. 255–256,
    /// DeepSeek-V3.2): `κ · mean(exp(new − old) · (new − ref))` — the weight
    /// is new-over-OLD, not new-over-ref. BOOK ERRATUM: the book's printed
    /// snippet has an unbalanced parenthesis; the expression above is the
    /// intended contract.
    @Test(.tags(.unit))
    func klPenaltyValueAndSign() throws {
        // Plain: logps [−5,−20] vs refs [−6,−18] → diffs [+1,−2] → mean −0.5.
        let plain = try PolicyMath.klPenalty(
            logprobs: [-5, -20],
            referenceLogprobs: [-6, -18],
            kappa: 0.02)
        #expect(abs(plain - (-0.01)) < 1e-12, "0.02 * mean([+1, -2]) = -0.01")

        let disabled = try PolicyMath.klPenalty(
            logprobs: [-5, -20],
            referenceLogprobs: [-6, -18],
            kappa: 0)
        #expect(disabled == 0, "kappa = 0 disables the plain KL penalty exactly")

        // Importance-weighted: new [−5,−20], old [−4,−21], ref [−6,−18].
        // Terms: exp(−1)·(+1) + exp(+1)·(−2) = 0.36787944117144233 − 5.43656365691809.
        // κ · mean = 0.02 · ((0.36787944117144233 − 5.43656365691809) / 2)
        //          = −0.050686842157466486.
        let weighted = try PolicyMath.importanceWeightedKLPenalty(
            newLogprobs: [-5, -20],
            oldLogprobs: [-4, -21],
            referenceLogprobs: [-6, -18],
            kappa: 0.02)
        #expect(abs(weighted - (-0.050686842157466486)) < 1e-9,
                "importance-weighted KL: hand-computed value and negative sign")

        let weightedDisabled = try PolicyMath.importanceWeightedKLPenalty(
            newLogprobs: [-5, -20],
            oldLogprobs: [-4, -21],
            referenceLogprobs: [-6, -18],
            kappa: 0)
        #expect(weightedDisabled == 0, "kappa = 0 disables the importance-weighted variant exactly")
    }

    // MARK: - Test 3

    /// Plan Ch07 test 3. Shannon entropy in nats with 0·ln(0) = 0:
    /// uniform over V → ln(V); one-hot → 0; anything in between is strictly
    /// inside (0, ln V).
    @Test(.tags(.unit))
    func entropyBounds() throws {
        let v = 7
        let lnV = log(Double(v))

        let uniform = [Double](repeating: 1.0 / Double(v), count: v)
        let uniformEntropy = try PolicyEntropy.entropy(probabilities: uniform)
        #expect(abs(uniformEntropy - lnV) < 1e-9, "uniform over V=7 -> ln(7)")

        var oneHot = [Double](repeating: 0.0, count: v)
        oneHot[2] = 1.0
        let oneHotEntropy = try PolicyEntropy.entropy(probabilities: oneHot)
        #expect(oneHotEntropy == 0.0, "one-hot -> 0 (0*ln0 = 0)")

        // Several random distributions: normalized positive SplitMix64 draws.
        var rng = SplitMix64(seed: 7)
        for trial in 0..<5 {
            var draws = (0..<v).map { _ in Double.random(in: 0.05...1.0, using: &rng) }
            let total = draws.reduce(0, +)
            draws = draws.map { $0 / total }
            let h = try PolicyEntropy.entropy(probabilities: draws)
            #expect(h > 0.0 && h < lnV, "random distribution \(trial) strictly inside (0, ln 7)")
        }
    }

    // MARK: - Test 4

    /// Plan Ch07 test 4 (ch. 7 amendment). Live next-token policy entropy
    /// from `CoreAIDecoder` logits during decode — a genuinely on-device
    /// Track B capability Track A can never offer. 16 greedy steps must
    /// yield exactly 16 finite entropy values in [0, ln vocabSize], attached
    /// to a `RunLogger` entry for the base-vs-RLVR-vs-distilled figures.
    @Test(
        .tags(.device),
        .enabled(
            if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
            TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func liveEntropyDuringDecode() async throws {
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let model = try CoreAIBackend(bundleURL: bundleURL, id: .coreAI_qwen3_0_6b_base)

        let vocabSize = model.metadata.vocabSize
        try #require(vocabSize > 0, "loaded bundle must report its vocab size")
        let lnV = log(Double(vocabSize))

        let prompt = try model.tokenizer.encode("What is 2 + 2?")
        let result = try await DecodingLoop.generateWithEntropyTrace(
            model: model,
            prompt: prompt,
            maxNewTokens: 16,
            sampling: .greedy)

        #expect(result.entropyTrace.count == 16, "one entropy value per greedy decode step")
        for (step, h) in result.entropyTrace.enumerated() {
            #expect(h.isFinite, "entropy at step \(step) must be finite")
            #expect(h >= 0.0 && h <= lnV, "entropy at step \(step) must lie in [0, ln vocabSize]")
        }

        let entry = RunLogEntry(
            label: "ch07-live-entropy-base",
            backend: .coreAI_qwen3_0_6b_base,
            timestamp: Date(),
            text: try model.tokenizer.decode(result.tokens),
            tokenCount: result.tokens.count,
            wallTime: 0,
            tokensPerSecond: nil,
            sampling: .greedy,
            entropyTrace: result.entropyTrace)
        let logURL = try await RunLogger.shared.log(entry)
        #expect(logURL.isFileURL, "entropy trace is attached to a run-log entry on disk")
    }

    // MARK: - Test 5

    /// Plan Ch07 test 5 — Exercise 7.1's precondition. The base Qwen3
    /// tokenizer lacks `<think>`/`</think>` as single tokens (they tokenize
    /// to sub-words) but reserves IDs 151667/151668; the reasoning-variant
    /// tokenizer has them natively. Per the ch. 7 amendment, tag-augmentation
    /// of the base tokenizer happens at *export time* (tokenizer resource),
    /// never in Swift — so the fixture records the reasoning tokenizer's
    /// single-token IDs and this test pins them to `SpecialTokens`.
    /// Red until `think_tag_tokens.json` is recorded — intended.
    @Test(.tags(.unit))
    func thinkTagsAreSingleTokens() throws {
        let fixture = try Fixtures.load(ThinkTagFixture.self, from: "think_tag_tokens.json")

        #expect(fixture.openText == "<think>")
        #expect(fixture.closeText == "</think>")
        #expect(fixture.openID == SpecialTokens.thinkOpen)
        #expect(fixture.openID == 151_667)
        #expect(fixture.closeID == SpecialTokens.thinkClose)
        #expect(fixture.closeID == 151_668)
    }

    // MARK: - Test 6

    /// Plan Ch07 test 6 — Exercise 7.1. `reward_format` operates on token IDs
    /// and `promptLen` exactly like the book: 1.0 iff the *generated* region
    /// (`tokenIDs[promptLength...]`) contains `<think>` (151667) before
    /// `</think>` (151668); occurrences inside the prompt don't count.
    @Test(.tags(.unit))
    func formatRewardRequiresOrderedPairInGeneration() throws {
        let open = SpecialTokens.thinkOpen
        let close = SpecialTokens.thinkClose
        let fillerPrompt = [1, 2, 3, 4]
        let promptLength = 4

        struct FormatCase {
            let label: String
            let prompt: [Int]
            let generated: [Int]
            let expected: Double
        }

        let cases: [FormatCase] = [
            FormatCase(label: "ordered pair in generated region -> 1.0",
                       prompt: fillerPrompt, generated: [open, 11, close, 12], expected: 1.0),
            FormatCase(label: "reversed pair (close before open) -> 0.0",
                       prompt: fillerPrompt, generated: [close, 11, open, 12], expected: 0.0),
            FormatCase(label: "missing close -> 0.0",
                       prompt: fillerPrompt, generated: [open, 11, 12], expected: 0.0),
            FormatCase(label: "missing open -> 0.0",
                       prompt: fillerPrompt, generated: [11, close, 12], expected: 0.0),
            FormatCase(label: "tags only inside the prompt region, generation clean -> 0.0",
                       prompt: [open, 11, close, 12], generated: [13, 14, 15], expected: 0.0),
        ]

        for c in cases {
            let reward = try FormatReward.reward(
                tokenIDs: c.prompt + c.generated,
                promptLength: promptLength)
            #expect(reward == c.expected, "\(c.label)")
        }
    }

    // MARK: - Test 7

    /// Plan Ch07 test 7 — Exercise 7.2: gate the format reward on a
    /// configurable predicate over the rollout. Appendix B's printed solution
    /// (pp. 330–331), verbatim:
    /// "This is one way to disable the reward when the correctness reward
    /// (rlvr_reward) is 0.0:  if conditional_reward: format_reward *=
    /// rlvr_reward;  reward = rlvr_reward + format_reward_weight *
    /// format_reward" — i.e. multiplicative gating on rlvr_reward, not an
    /// if-branch. The book's condition is the predicate `{ $0.reward == 1.0 }`;
    /// the wiring is generic, so a second predicate exercises it too.
    @Test(.tags(.unit))
    func conditionalFormatReward() throws {
        let open = SpecialTokens.thinkOpen
        let close = SpecialTokens.thinkClose
        let prompt = [1, 2, 3, 4]
        let promptLength = 4

        func makeRollout(reward: Double?, generated: [Int]) -> Rollout {
            Rollout(
                text: "",
                tokenIDs: prompt + generated,
                generatedLength: generated.count,
                reward: reward,
                extractedAnswer: nil,
                seed: 7)
        }

        let validGeneration = [open, 11, close, 12]

        // Book condition: predicate over correctness (rlvr) reward.
        let correctRollout = makeRollout(reward: 1.0, generated: validGeneration)
        let gatedOnCorrect = try FormatReward.conditionalReward(
            rollout: correctRollout,
            promptLength: promptLength,
            predicate: { $0.reward == 1.0 })
        #expect(gatedOnCorrect == 1.0, "reward == 1.0: gate passes, equals the unconditional reward")

        let unconditional = try FormatReward.reward(
            tokenIDs: correctRollout.tokenIDs,
            promptLength: promptLength)
        #expect(gatedOnCorrect == unconditional, "predicate true -> identical to unconditional reward")

        let incorrectRollout = makeRollout(reward: 0.0, generated: validGeneration)
        let gatedOnIncorrect = try FormatReward.conditionalReward(
            rollout: incorrectRollout,
            promptLength: promptLength,
            predicate: { $0.reward == 1.0 })
        #expect(gatedOnIncorrect == 0.0, "reward == 0.0: gated to 0.0 despite valid ordered tags")

        // Second predicate: response-length condition, same wiring.
        let shortRollout = makeRollout(reward: nil, generated: validGeneration)
        let shortGated = try FormatReward.conditionalReward(
            rollout: shortRollout,
            promptLength: promptLength,
            predicate: { $0.generatedLength < 100 })
        #expect(shortGated == 1.0, "generatedLength 4 < 100: predicate true -> 1.0")

        let longGeneration = [open, 11, close] + [Int](repeating: 12, count: 97)
        let longRollout = makeRollout(reward: nil, generated: longGeneration)
        let longGated = try FormatReward.conditionalReward(
            rollout: longRollout,
            promptLength: promptLength,
            predicate: { $0.generatedLength < 100 })
        #expect(longGated == 0.0, "generatedLength 100: predicate false -> 0.0 despite valid tags")
    }

    // MARK: - Test 8

    /// Plan Ch07 test 8. The book's GRPO metrics CSV (ch. 6 schema: step,
    /// loss, mean reward, mean response length) plus the extended columns
    /// ch. 7 adds (advantage statistics, policy entropy) parses into typed
    /// rows with extras keyed by header name; `parse(render(series))`
    /// round-trips the row count. The bundled fixture part is optional so
    /// the parser contract is testable before recording.
    @Test(.tags(.unit))
    func trainingCSVParserReadsBookSchema() throws {
        let csv = """
        step,loss,reward_avg,avg_resp_len,advantage_std,policy_entropy
        1,0.52,0.10,180.0,0.95,2.31
        2,0.41,0.20,210.5,0.88,2.05
        3,0.35,0.30,240.25,0.75,1.90
        """

        let series = try TrainingCSV.parse(csv)
        #expect(series.columns == ["step", "loss", "reward_avg", "avg_resp_len", "advantage_std", "policy_entropy"],
                "header names preserved in file order")
        #expect(series.rows.count == 3, "three data rows")

        let first = try #require(series.rows.first)
        #expect(first.step == 1)
        #expect(abs(first.loss - 0.52) < 1e-12)
        #expect(abs(first.rewardAvg - 0.10) < 1e-12)
        #expect(abs(first.avgResponseLength - 180.0) < 1e-12)
        let advantageStd = try #require(first.extras["advantage_std"], "ch. 7 extended column kept in extras")
        #expect(abs(advantageStd - 0.95) < 1e-12)
        let policyEntropy = try #require(first.extras["policy_entropy"], "ch. 7 extended column kept in extras")
        #expect(abs(policyEntropy - 2.31) < 1e-12)

        let last = try #require(series.rows.last)
        #expect(last.step == 3)
        #expect(abs(last.avgResponseLength - 240.25) < 1e-12)

        let reparsed = try TrainingCSV.parse(TrainingCSV.render(series))
        #expect(reparsed.rows.count == series.rows.count, "parse(render(series)) preserves row count")

        // Optional: the recorded Mac-run fixture, once it exists.
        if Fixtures.exists("training_metrics_sample.csv") {
            let fixtureText = try Fixtures.loadText("training_metrics_sample.csv")
            let fixtureSeries = try TrainingCSV.parse(fixtureText)
            #expect(fixtureSeries.rows.count > 0, "recorded training_metrics_sample.csv parses to rows")
        }
    }
}

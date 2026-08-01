import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 6 — Training reasoning models with reinforcement learning
/// (book pp. 179–224; plan §Ch6, REASONING_MODEL_TDD_PLAN.md lines 292–318).
///
/// RLVR with GRPO, deliberately minimal (clipping and KL are chapter 7).
/// The honest split: all GRPO *math* is pure Swift and unit-tested here;
/// training runs on the Mac with the book's own code; checkpoints come back
/// to the phone for the A/B eval harness (test 10).
@Suite("Chapter 6 — GRPO / RLVR")
struct Ch06_GRPOTests {

    // MARK: - Shared helpers

    /// One inline training problem for the on-device rollout tests (6, 8).
    private static let toyProblem = MathProblem(
        problem: "What is 2+2?",
        answer: "4",
        solution: "2 + 2 = 4, so the answer is \\boxed{4}.",
        level: 1,
        subject: "Prealgebra",
        uniqueID: "ch06/toy/2plus2")

    /// Resolves the base Qwen3-0.6B artifact via ModelStore (missing artifact
    /// fails with the export hint) and loads the Track B backend.
    private static func makeBaseModel() throws -> CoreAIBackend {
        let url = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        return try CoreAIBackend(bundleURL: url, id: .coreAI_qwen3_0_6b_base)
    }

    // MARK: - 1. Reward = verifier verdict (plan item 1)

    /// Plan §Ch6 test 1. The RLVR reward *is* the chapter 3 verifier's
    /// verdict: 1.0 iff the rollout's boxed answer grades correct against the
    /// ground truth, with the ch. 3 extraction fallback rules (last number in
    /// unboxed text) applying. This tests the adapter, not the grader.
    @Test(.tags(.unit))
    func rewardIsVerifierVerdict() throws {
        let correctBoxed = try Rewards.correctness(
            rolloutText: "...therefore \\boxed{14/3} is the result.",
            groundTruth: "14/3")
        #expect(correctBoxed == 1.0, "correct boxed answer → reward 1.0")

        let wrongBoxed = try Rewards.correctness(
            rolloutText: "...therefore \\boxed{5/3} is the result.",
            groundTruth: "14/3")
        #expect(wrongBoxed == 0.0, "wrong boxed answer → reward 0.0")

        let unboxedLastNumber = try Rewards.correctness(
            rolloutText: "No box here: first I compute 10 - 3, which gives 7",
            groundTruth: "7")
        #expect(unboxedLastNumber == 1.0,
                "unboxed text whose LAST number matches ground truth → 1.0 (ch. 3 fallback rules)")

        let garbage = try Rewards.correctness(
            rolloutText: "I have no idea how to approach this problem.",
            groundTruth: "14/3")
        #expect(garbage == 0.0, "pure garbage (no box, no number) → reward 0.0")
    }

    // MARK: - 2. Group-standardized advantages (plan item 2)

    /// Plan §Ch6 test 2; book Listing 6.8 (printed p. 201):
    /// `(rewards - mean) / (std + 1e-4)` where std is the SAMPLE standard
    /// deviation (ddof=1 — pinned by the book's own output
    /// [1,1,0,0] → [0.8659, 0.8659, -0.8659, -0.8659]).
    @Test(.tags(.unit))
    func advantagesStandardizePerGroup() throws {
        // Exact value with ε=1e-4: 0.5 / (sqrt(1/3) + 1e-4) = 0.86588…
        let group4 = try Advantages.groupStandardized([1, 1, 0, 0])
        try #require(group4.count == 4)
        let expected4 = [0.86588, 0.86588, -0.86588, -0.86588]
        for (i, pair) in zip(group4, expected4).enumerated() {
            #expect(abs(pair.0 - pair.1) < 1e-3, "[1,1,0,0] advantage \(i) → \(pair.1) ± 1e-3")
        }

        let group2 = try Advantages.groupStandardized([1, 0])
        try #require(group2.count == 2)
        let expected2 = [0.707, -0.707]
        for (i, pair) in zip(group2, expected2).enumerated() {
            #expect(abs(pair.0 - pair.1) < 1e-3, "[1,0] advantage \(i) → \(pair.1) ± 1e-3")
        }
    }

    // MARK: - 3. All-equal rewards zero everything (plan item 3)

    /// Plan §Ch6 test 3; Exercise 6.2 as executable knowledge (appendix B,
    /// printed p. 329), verbatim:
    ///
    /// "This behavior is intentional. If all rollouts are equally bad or
    /// equally good, there is no relative signal to tell the model which
    /// behavior to reinforce or suppress. Intuitively, if the model answers
    /// all the questions correctly, there is no need to update it.
    /// Conversely, if the model answers all the questions incorrectly, we
    /// don't want to update the model to reinforce that behavior."
    @Test(.tags(.unit))
    func allEqualRewardsZeroEverything() throws {
        let allEqualGroups: [(label: String, rewards: [Double])] = [
            ("[0,0,0,0]", [0, 0, 0, 0]),
            ("[1,1,1,1]", [1, 1, 1, 1]),
        ]
        for group in allEqualGroups {
            let advantages = try Advantages.groupStandardized(group.rewards)
            try #require(advantages.count == 4)
            for (i, a) in advantages.enumerated() {
                #expect(abs(a) < 1e-12, "\(group.label): advantage \(i) is exactly 0")
            }
        }

        let loss = try GRPO.loss(
            advantages: [0, 0, 0, 0],
            sequenceLogprobs: [-5, -9, -2, -11])
        #expect(loss == 0, "all-zero advantages → loss == 0 regardless of seq logprobs (zero gradient)")
    }

    // MARK: - 4. GRPO loss on toy values (plan item 4)

    /// Plan §Ch6 test 4. loss = -mean(advantage · seqLogprob). Sign
    /// conventions pinned forever: advantages [1, −1], seqLogprobs [−5, −20]
    /// → −((1·−5) + (−1·−20))/2 = −7.5 exactly (`==` on Double is fine for
    /// these values).
    @Test(.tags(.unit))
    func grpoLossOnToyValues() throws {
        let loss = try GRPO.loss(advantages: [1, -1], sequenceLogprobs: [-5, -20])
        #expect(loss == -7.5, "-((1·-5) + (-1·-20))/2 == -7.5 exactly")
    }

    // MARK: - 5. Sequence logprob is the sum, not the mean (plan item 5)

    /// Plan §Ch6 test 5. The RL path scores each rollout with the SUMMED
    /// (sequence-level) logprob — length normalization would silently rescale
    /// the learning signal. Same synthetic data as ch. 5 test 4:
    /// perToken [ln 0.5, ln 0.25, ln 0.125].
    @Test(.tags(.unit))
    func seqLogprobIsSumNotMean() throws {
        let perToken = [log(0.5), log(0.25), log(0.125)]
        let sum = try GRPO.sequenceLogprob(perTokenLogprobs: perToken)
        #expect(abs(sum - (-4.1588830833596715)) < 1e-9,
                "sequence logprob is the sum (-6·ln 2) ± 1e-9")

        let mean = -1.3862943611198906
        #expect(abs(sum - mean) > 1e-6,
                "explicitly NOT the length-normalized mean (-2·ln 2)")
    }

    // MARK: - 6. Rollout sampler produces a group (plan item 6)

    /// Plan §Ch6 test 6. G=4 rollouts on one training problem, sampled
    /// on-device with the ch. 4 samplers (rollout collection runs on the
    /// iPhone even though the weight update does not).
    ///
    /// Seed note (DIVERGENCE D-005): chapter 6's own code seeds torch
    /// globally once; the explicit per-rollout `base+i+1` rule is chapter 4's
    /// (Listing 4.17); we reuse it because our RNG is per-draw seeded.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func rolloutSamplerProducesGroup() async throws {
        let model = try Self.makeBaseModel()
        let sampler = RolloutSampler(
            groupSize: 4,
            sampling: .sampled(temperature: 0.8, topP: 0.9),
            baseSeed: 100,
            maxNewTokens: 256)

        let rollouts = try await sampler.sample(problem: Self.toyProblem, model: model)
        try #require(rollouts.count == 4, "G=4 → four rollouts")

        let seeds = rollouts.map(\.seed)
        #expect(seeds == [101, 102, 103, 104], "per-rollout seeds follow base+i+1 (D-005)")
        #expect(Set(seeds).count == 4, "per-rollout seeds are distinct")

        for (i, rollout) in rollouts.enumerated() {
            #expect(rollout.generatedLength > 0, "rollout \(i) generated at least one token")
            #expect(rollout.reward != nil, "rollout \(i) has a recorded reward")
            #expect(rollout.extractedAnswer != nil, "rollout \(i) has an extracted answer recorded")
        }
    }

    // MARK: - 7. Device summed logprob matches the Mac golden (plan item 7)

    /// Plan §Ch6 test 7 — the summed variant of ch. 5's logprob golden
    /// (`logprob_golden.json`, recorded from the exported artifact on the
    /// Mac, never bf16 PyTorch).
    @Test(
        .tags(.device, .parity),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)),
        .enabled(if: Fixtures.exists("logprob_golden.json"),
                 Fixtures.skipMessage("logprob_golden.json")))
    func deviceSeqLogprobMatchesMacGolden() async throws {
        let golden = try Fixtures.load(LogprobGoldenFixture.self, from: "logprob_golden.json")
        let model = try Self.makeBaseModel()

        let promptTokens = try model.tokenizer.encode(golden.prompt)
        let answerTokens = try model.tokenizer.encode(golden.answer)
        let perToken = try await model.answerTokenLogprobs(prompt: promptTokens, answer: answerTokens)
        let sum = try GRPO.sequenceLogprob(perTokenLogprobs: perToken)

        // Ch. 5's per-token mean tolerance (1e-2, quantized-graph drift)
        // scaled to the sum: the summed logprob accumulates up to one
        // mean-sized error per answer token.
        let answerTokenCount = answerTokens.count
        let tolerance = 1e-2 * Double(max(1, answerTokenCount))
        #expect(abs(sum - golden.sumLogprob) < tolerance,
                "summed answer logprob within 1e-2 × \(max(1, answerTokenCount)) of the Mac golden")
    }

    // MARK: - 8. Full GRPO stage pass on device (plan item 8)

    /// Plan §Ch6 test 8. Full stage pass on one problem: rollouts → rewards →
    /// advantages → seqLogprobs → loss value. Returns the same result-bundle
    /// shape as the book's single-step GRPO function (loss, rewards,
    /// per-sample metadata). No optimizer — value only (the iPhone does not
    /// train; ch. 6 amendment (a)).
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func grpoStagePipelineComputesLossOnDevice() async throws {
        let model = try Self.makeBaseModel()

        let result = try await GRPOStage.computeLoss(
            problem: Self.toyProblem,
            model: model,
            groupSize: 4,
            sampling: .sampled(temperature: 0.8, topP: 0.9),
            baseSeed: 100,
            maxNewTokens: 256)

        #expect(result.rollouts.count == 4, "result bundle carries all 4 rollouts")
        #expect(result.rewards.count == 4, "one reward per rollout")
        #expect(result.advantages.count == 4, "one advantage per rollout")
        #expect(result.sequenceLogprobs.count == 4, "one summed logprob per rollout")
        #expect(result.loss.isFinite, "loss is a finite value")
    }

    // MARK: - 9. Combined reward shaping (plan item 9)

    /// Plan §Ch6 test 9; Exercise 6.1: `reward = w_c·correctness + w_f·format`,
    /// weights configurable, result clamped to a documented range. The book's
    /// own combination (appendix B) is
    /// `rlvr_reward + format_reward_weight * format_reward`, i.e. w_c = 1;
    /// with rewards in {0, 1} the documented range is [0, w_c + w_f] before
    /// clamping.
    @Test(.tags(.unit))
    func combinedRewardShaping() throws {
        let cases: [(label: String,
                     correctness: Double,
                     format: Double,
                     weights: Rewards.CombinedWeights,
                     range: ClosedRange<Double>,
                     expected: Double)] = [
            ("c=1,f=1,w=(1.0,0.5) → 1.5",
             1, 1, .init(correctness: 1.0, format: 0.5), 0...2, 1.5),
            ("c=0,f=1,w=(1.0,0.5) → 0.5",
             0, 1, .init(correctness: 1.0, format: 0.5), 0...2, 0.5),
            ("c=1,f=0,w=(1.0,0.5) → 1.0",
             1, 0, .init(correctness: 1.0, format: 0.5), 0...2, 1.0),
            ("clamping: c=1,f=1,w=(2.0,1.0),clampedTo:0...2 → 2.0",
             1, 1, .init(correctness: 2.0, format: 1.0), 0...2, 2.0),
            ("c=0,f=0,any weights → 0.0",
             0, 0, .init(correctness: 2.0, format: 1.0), 0...2, 0.0),
        ]

        for testCase in cases {
            let got = try Rewards.combined(
                correctness: testCase.correctness,
                format: testCase.format,
                weights: testCase.weights,
                clampedTo: testCase.range)
            #expect(abs(got - testCase.expected) < 1e-12, Comment(rawValue: testCase.label))
        }
    }

    // MARK: - 10. Checkpoint A/B eval report (plan item 10, milestone M4)

    /// Plan §Ch6 test 10 — MILESTONE: red until the first Mac training run +
    /// `tools/export_checkpoint.py` export lands (M4). Gated ONLY on the
    /// heavy switch: when run explicitly it must FAIL on missing artifacts
    /// (the `artifactMissing` error names the export pipeline), not skip —
    /// milestone tests are the roadmap.
    ///
    /// Base vs. RLVR step-N artifacts on dev25: accuracy pair, mean-length
    /// pair (RLVR characteristically lengthens responses), and ≥1 differing
    /// output — the two models must not be byte-identical in behavior.
    @Test(
        .tags(.device, .heavy, .milestone),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)))
    func checkpointABEvalReport() async throws {
        // Resolve both artifacts via ModelStore; a missing RLVR checkpoint
        // throws .artifactMissing whose message names the export pipeline.
        let baseURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let rlvrURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_rlvr)

        let base = try CoreAIBackend(bundleURL: baseURL, id: .coreAI_qwen3_0_6b_base)
        let candidate = try CoreAIBackend(bundleURL: rlvrURL, id: .coreAI_qwen3_0_6b_rlvr)

        let dev25 = try MathDataset.dev25()
        let report = try await ABEvalHarness.compare(
            base: base,
            candidate: candidate,
            problems: dev25,
            dataset: "dev25")

        #expect((0.0...1.0).contains(report.baseline.accuracy), "baseline accuracy figure present")
        #expect((0.0...1.0).contains(report.candidate.accuracy), "candidate accuracy figure present")
        #expect(report.baseline.avgResponseLength.isFinite && report.baseline.avgResponseLength >= 0,
                "baseline mean response length present")
        #expect(report.candidate.avgResponseLength.isFinite && report.candidate.avgResponseLength >= 0,
                "candidate mean response length present")
        #expect(report.anyBehavioralDifference,
                "≥1 differing output on dev25 — the two models are not byte-identical in behavior")
    }
}

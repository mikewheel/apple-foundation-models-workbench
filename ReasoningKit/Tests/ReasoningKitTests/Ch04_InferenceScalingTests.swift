import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 4 — Improving reasoning with inference-time scaling (book pp. 94–135;
/// plan lines 235–261). Three ideas under test: (1) chain-of-thought prompting
/// (the p. 100 suffix, already pinned as `PromptTemplates.cotSuffix`);
/// (2) from-scratch sampling — temperature rescaling, stable softmax,
/// seeded multinomial draw, top-p nucleus filter (book §§4.3–4.5);
/// (3) self-consistency — sample k, extract, majority vote (Listing 4.17:
/// defaults k=10, T=0.8, p=0.9, max_new_tokens=2048; per-sample seeds
/// `seed + i + 1`; tie among the most frequent → no answer).
@Suite("Chapter 4 — Inference-time scaling")
struct Ch04_InferenceScalingTests {

    // MARK: - Helpers (nested: private top-level names collide across files)

    /// temperature-scale → softmax → Shannon entropy, the ch. 4 pipeline.
    private func entropyAfterScaling(_ logits: [Double], temperature: Double) throws -> Double {
        try PolicyEntropy.entropy(
            probabilities: Samplers.softmax(Samplers.scaled(logits, temperature: temperature)))
    }

    /// A `vocab`-wide logits row whose argmax is `peak`.
    private static func oneHotRow(vocab: Int, peak: Int) -> [Double] {
        var row = [Double](repeating: 0.0, count: vocab)
        row[peak] = 10.0
        return row
    }

    private struct TopPCase {
        let label: String
        let probs: [Double]
        let p: Double
        /// Indices that must stay in the nucleus (strictly positive after the
        /// filter); everything else must be exactly 0.
        let kept: Set<Int>
    }

    // MARK: - 1. Softmax stability (book §4.4; plan Ch04 test 1)

    /// Book §4.4: softmax must be computed max-subtracted so 1e4-scale logits
    /// produce no NaN/Inf and the distribution still sums to 1 ± 1e-9.
    @Test(.tags(.unit))
    func softmaxIsStableAndSumsToOne() throws {
        let extreme = try Samplers.softmax([10_000.0, 9_999.0, 0.0, -10_000.0])
        try #require(extreme.count == 4)
        for (i, prob) in extreme.enumerated() {
            #expect(prob.isFinite, "extreme logits: prob[\(i)] must be finite (no NaN/Inf)")
            #expect(prob >= 0, "extreme logits: prob[\(i)] must be non-negative")
        }
        #expect(abs(extreme.reduce(0, +) - 1.0) < 1e-9, "extreme logits: Σp = 1 ± 1e-9")

        // Plain sanity row: descending logits → descending probabilities.
        let plain = try Samplers.softmax([2.0, 1.0, 0.0])
        try #require(plain.count == 3)
        #expect(abs(plain.reduce(0, +) - 1.0) < 1e-9, "sanity row [2,1,0]: Σp = 1 ± 1e-9")
        #expect(plain[0] > plain[1], "sanity row: p0 > p1")
        #expect(plain[1] > plain[2], "sanity row: p1 > p2")
    }

    // MARK: - 2. Temperature (book §4.3; plan Ch04 test 2)

    /// Book §4.3: T > 1 flattens, T < 1 sharpens — entropy(T=2.0) >
    /// entropy(T=1.0) > entropy(T=0.5) over base logits [2,1,0]. The T=0.5
    /// probabilities are hand-computed inline: scaled logits are [4,2,0], so
    /// p = [e⁴, e², 1] / (e⁴ + e² + 1), each matched to 1e-6.
    @Test(.tags(.unit))
    func temperatureReshapesDistribution() throws {
        let base: [Double] = [2.0, 1.0, 0.0]

        let hHigh = try entropyAfterScaling(base, temperature: 2.0)
        let hMid = try entropyAfterScaling(base, temperature: 1.0)
        let hLow = try entropyAfterScaling(base, temperature: 0.5)
        #expect(hHigh > hMid, "entropy(T=2.0) > entropy(T=1.0): higher T flattens")
        #expect(hMid > hLow, "entropy(T=1.0) > entropy(T=0.5): lower T sharpens")

        // Hand computation for T=0.5: [2,1,0] / 0.5 = [4,2,0].
        let z = exp(4.0) + exp(2.0) + 1.0
        let expected = [exp(4.0) / z, exp(2.0) / z, 1.0 / z]
        let probs = try Samplers.softmax(Samplers.scaled(base, temperature: 0.5))
        try #require(probs.count == 3)
        for i in 0..<3 {
            #expect(abs(probs[i] - expected[i]) < 1e-6,
                    "T=0.5 prob[\(i)] must match hand-computed e-power ratio to 1e-6")
        }
    }

    // MARK: - 3. Greedy = argmax (book §4.2's temperature-0 flag; plan Ch04 test 3)

    /// The generator's `.greedy` path must agree with `Samplers.argmax` on
    /// scripted mock logits. Row 0 (returned by prefill) feeds generated
    /// token 1, row 1 feeds token 2, row 2 feeds token 3; row 3 is unused
    /// buffer.
    @Test(.tags(.unit))
    func greedyEqualsArgmaxAtTZeroFlag() async throws {
        let vocab = 8
        // Four distinct rows; no argmax at the EOS token (0) so the loop
        // never stops early.
        let rows: [[Double]] = [
            Self.oneHotRow(vocab: vocab, peak: 3),
            Self.oneHotRow(vocab: vocab, peak: 5),
            Self.oneHotRow(vocab: vocab, peak: 2),
            Self.oneHotRow(vocab: vocab, peak: 6),
        ]
        let model = MockTokenLevelModel(
            logitsScript: rows,
            tokenizer: MockTokenizer(vocabSize: vocab, eosTokenID: 0))

        let generated = try await DecodingLoop.generate(
            model: model,
            prompt: [1, 2, 3],
            maxNewTokens: 3,
            sampling: .greedy)

        let expected = rows.prefix(3).map { Samplers.argmax($0) }
        #expect(generated == expected, "greedy path must equal per-row argmax: \(expected)")
    }

    // MARK: - 4. Seeded multinomial (book §4.4; plan Ch04 test 4)

    /// Determinism: two samplers with seed 42 produce identical 10,000-draw
    /// sequences. Calibration: empirical frequencies within ±0.02 of
    /// p = [0.7, 0.2, 0.1].
    // TODO: freeze a literal draw-sequence prefix snapshot once the sampler is implemented
    @Test(.tags(.unit))
    func multinomialSamplerIsSeededAndCalibrated() throws {
        let p: [Double] = [0.7, 0.2, 0.1]
        let draws = 10_000

        var first = MultinomialSampler(seed: 42)
        var second = MultinomialSampler(seed: 42)
        var firstDraws: [Int] = []
        var secondDraws: [Int] = []
        firstDraws.reserveCapacity(draws)
        secondDraws.reserveCapacity(draws)
        for _ in 0..<draws {
            firstDraws.append(try first.sample(p))
            secondDraws.append(try second.sample(p))
        }
        #expect(firstDraws == secondDraws, "same seed (42) → identical draw sequences")
        try #require(firstDraws.allSatisfy { p.indices.contains($0) },
                     "every draw must be a valid category index")

        var counts = [Int](repeating: 0, count: p.count)
        for d in firstDraws { counts[d] += 1 }
        for i in p.indices {
            let freq = Double(counts[i]) / Double(draws)
            #expect(abs(freq - p[i]) < 0.02,
                    "category \(i): empirical frequency \(freq) within ±0.02 of \(p[i])")
        }
    }

    // MARK: - 5–6. Top-p nucleus filter (book §4.5; plan Ch04 tests 5–6)

    /// Book §4.5 semantics: sort descending, keep the minimal prefix whose
    /// cumulative probability REACHES p — the boundary token that crosses p is
    /// included — renormalize, zeros outside the nucleus. Tie-breaking is
    /// stable order: among equal probabilities the earlier index wins.
    @Test(.tags(.unit))
    func topPKeepsMinimalNucleus() throws {
        let cases: [TopPCase] = [
            TopPCase(label: "p=1.0 keeps all",
                     probs: [0.5, 0.3, 0.2], p: 1.0, kept: [0, 1, 2]),
            TopPCase(label: "tiny p=0.05 keeps only argmax",
                     probs: [0.5, 0.3, 0.2], p: 0.05, kept: [0]),
            TopPCase(label: "boundary p=0.8 reached exactly AT token 1 → boundary token included",
                     probs: [0.5, 0.3, 0.2], p: 0.8, kept: [0, 1]),
            TopPCase(label: "tie 0.3/0.3 at p=0.7 → earlier index wins (index 1 in, index 2 out)",
                     probs: [0.4, 0.3, 0.3], p: 0.7, kept: [0, 1]),
        ]

        for c in cases {
            let filtered = try Samplers.topP(c.probs, p: c.p)
            try #require(filtered.count == c.probs.count, "\(c.label): full-size distribution")
            for i in filtered.indices {
                if c.kept.contains(i) {
                    #expect(filtered[i] > 0, "\(c.label): index \(i) must stay in the nucleus")
                } else {
                    #expect(filtered[i] == 0, "\(c.label): index \(i) must be exactly zero")
                }
            }
        }
    }

    /// After filtering, the surviving mass is renormalized to Σ = 1 ± 1e-9 and
    /// zeroed entries stay exactly 0 (book §4.5; plan Ch04 test 6).
    @Test(.tags(.unit))
    func topPRenormalizes() throws {
        let filtered = try Samplers.topP([0.5, 0.3, 0.2], p: 0.8)
        try #require(filtered.count == 3)
        #expect(abs(filtered.reduce(0, +) - 1.0) < 1e-9, "filtered distribution sums to 1 ± 1e-9")
        #expect(filtered[2] == 0, "outside-nucleus entry stays exactly 0")
    }

    // MARK: - 7. Seeded sampled generation on-device (plan Ch04 test 7)

    /// Track B: with `SamplingSpec.sampled(temperature: 0.8, topP: 0.9,
    /// seed: s)`, the same seed reproduces the identical 64-token sequence;
    /// across seeds {1, 2, 3} at least two sequences differ.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func sampledGenerationReproducibleWithSeed() async throws {
        let url = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let model = try CoreAIBackend(bundleURL: url)
        let prompt = try model.tokenizer.encode(
            PromptTemplates.mathBoxed(question: "What is $1+2+3$?"))

        func sequence(seed: UInt64) async throws -> [Int] {
            try await DecodingLoop.generate(
                model: model,
                prompt: prompt,
                maxNewTokens: 64,
                sampling: .sampled(temperature: 0.8, topP: 0.9, seed: seed))
        }

        let a1 = try await sequence(seed: 1)
        let a2 = try await sequence(seed: 1)
        #expect(a1 == a2, "same seed (1) → identical 64-token sequences")

        let b = try await sequence(seed: 2)
        let c = try await sequence(seed: 3)
        #expect(Set([a1, b, c]).count >= 2,
                "across seeds {1,2,3} at least two sequences must differ")
    }

    // MARK: - 8. Majority vote (book §4.6, Listing 4.17; plan Ch04 test 8)

    /// DIVERGENCE D-001: the book votes on raw extracted strings; we vote on
    /// `normalize(extract(answer))` so `14/3` and `\frac{14}{3}` pool together
    /// — a deliberate, logged divergence that strictly reduces spurious ties.
    @Test(.tags(.unit))
    func majorityVotePicksMostFrequent() throws {
        let raw = ["\\frac{14}{3}", "14/3", "5"]
        let keys = try raw.map { try MajorityVote.voteKey($0) }
        let outcome = try MajorityVote.winner(keys)
        #expect(outcome.winner == "(14)/(3)", "normalized key (14)/(3) wins")
        #expect(outcome.counts["(14)/(3)"] == 2, "winner pooled with count 2")
        #expect(outcome.counts["5"] == 1)
    }

    /// Book default (`self_consistency_vote`): a tie among the most frequent
    /// answers → no answer (nil winner).
    @Test(.tags(.unit))
    func majorityVoteTieReturnsNil() throws {
        let outcome = try MajorityVote.winner(["(14)/(3)", "5", "(14)/(3)", "5"])
        #expect(outcome.winner == nil, "2–2 tie under .none tiebreak → nil winner")
        #expect(outcome.counts["(14)/(3)"] == 2)
        #expect(outcome.counts["5"] == 2)
    }

    /// DIVERGENCE D-001 pin: both surface forms of 14/3 map to the same
    /// normalized vote key.
    @Test(.tags(.unit))
    func voteKeyIsNormalized() throws {
        #expect(try MajorityVote.voteKey("\\frac{14}{3}") == "(14)/(3)")
        #expect(try MajorityVote.voteKey("14/3") == "(14)/(3)")
    }

    // MARK: - 9. Self-consistency end-to-end (Listing 4.17; plan Ch04 test 9)

    /// k=5 on one inline MATH problem per track. The result must carry all
    /// samples (text/extracted/voteKey/seed), the counts, and a winner-or-nil;
    /// per-sample seeds follow the book rule `seed + i + 1` (Listing 4.17) and
    /// are distinct. A mock-backed sub-check proves Track A genuinely passes
    /// distinct seeds through the API (`recordedRequests.map(\.sampling.seed)`).
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func selfConsistencyEndToEndBothTracks() async throws {
        let question = "What is $1+2+3+4+5$?"
        let k = 5
        let config = SelfConsistencyConfig(k: k) // book defaults: T=0.8, p=0.9, baseSeed=0
        let runner = SelfConsistencyRunner(config: config)

        func check(_ result: SelfConsistencyResult, track: String) {
            #expect(result.samples.count == k, "\(track): result carries all \(k) samples")
            #expect(result.generationsRequested == k,
                    "\(track): no early stop configured → all \(k) generations requested")
            for (i, sample) in result.samples.enumerated() {
                #expect(sample.seed == config.baseSeed + UInt64(i) + 1,
                        "\(track) sample \(i): book seed rule seed+i+1 (Listing 4.17)")
                #expect(!sample.text.isEmpty, "\(track) sample \(i): raw text recorded")
                #expect(!sample.extracted.isEmpty, "\(track) sample \(i): extracted answer recorded")
                #expect(!sample.voteKey.isEmpty, "\(track) sample \(i): vote key recorded")
            }
            let seeds = result.samples.compactMap(\.seed)
            #expect(Set(seeds).count == k, "\(track): per-sample seeds are distinct")
            #expect(result.counts.values.reduce(0, +) == k,
                    "\(track): vote counts cover every sample")
            if let winner = result.winner {
                #expect(result.counts[winner] == result.counts.values.max(),
                        "\(track): a non-nil winner holds the max count")
            }
        }

        // Mock-backed sub-check: Track A must actually pass distinct seeds
        // through the request API (identical procedure, different ownership
        // of the mechanism — ch. 4 amendment).
        let mock = MockTextGenerator(script: ["\\boxed{15}"])
        let mockResult = try await runner.run(question: question, generator: mock)
        check(mockResult, track: "mock")
        let expectedSeeds: [UInt64?] = [1, 2, 3, 4, 5]
        #expect(mock.recordedRequests.map(\.sampling.seed) == expectedSeeds,
                "distinct seeds base+i+1 must reach the generator's request API")
        // The mock track is fully deterministic — every scripted answer is
        // \boxed{15} — so the pipeline's per-sample fields and the vote have
        // exact expected values, not just non-emptiness.
        #expect(mockResult.samples.allSatisfy { $0.extracted == "15" && $0.voteKey == "15" },
                "mock: extraction + normalized vote key for \\boxed{15}")
        #expect(mockResult.winner == "15", "mock: unanimous vote must produce a winner")
        #expect(mockResult.counts["15"] == 5, "mock: all five votes pool under one key")

        // Track A: Apple Foundation Models.
        let trackA = AppleFMBackend()
        let resultA = try await runner.run(question: question, generator: trackA)
        check(resultA, track: "Track A (appleFM)")

        // Track B: exported Qwen3-0.6B base artifact.
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let trackB = try CoreAIBackend(bundleURL: bundleURL)
        let resultB = try await runner.run(question: question, generator: trackB)
        check(resultB, track: "Track B (coreAI base)")
    }

    // MARK: - 10. CoT vs. direct length distribution (p. 100; plan Ch04 test 10)

    /// dev25 with the p. 100 CoT suffix vs. without, via `EvalHarness`. Both
    /// reports must exist and record a mean response length; the direction
    /// (CoT ≫ direct, as the book predicts) is analysis, not assertion.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func cotVariantChangesLengthDistribution() async throws {
        let problems = try MathDataset.dev25()
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let backend = try CoreAIBackend(bundleURL: bundleURL)
        let harness = EvalHarness()

        let cotReport = try await harness.run(
            backend: backend,
            problems: problems,
            dataset: "dev25",
            cotSuffix: true)
        let directReport = try await harness.run(
            backend: backend,
            problems: problems,
            dataset: "dev25",
            cotSuffix: false)

        #expect(cotReport.rows.count == problems.count, "CoT report covers all of dev25")
        #expect(directReport.rows.count == problems.count, "direct report covers all of dev25")
        #expect(cotReport.avgResponseLength > 0, "CoT report records a mean response length")
        #expect(directReport.avgResponseLength > 0, "direct report records a mean response length")
    }

    // MARK: - Exercise 4.1 (plan Ch04 exercises)

    /// CoT accuracy run on dev25 recorded via `Baselines.record`; the new
    /// record must persist ALONGSIDE any existing (e.g. ch. 3 greedy) baseline
    /// — append-only, never overwriting.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func cotAccuracyRunRecordedAgainstBaseline() async throws {
        let problems = try MathDataset.dev25()
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let backend = try CoreAIBackend(bundleURL: bundleURL)
        let harness = EvalHarness()

        let report = try await harness.run(
            backend: backend,
            problems: problems,
            dataset: "dev25",
            sampling: .greedy,
            cotSuffix: true)

        let prior = try Baselines.records(backend: .coreAI_qwen3_0_6b_base, dataset: "dev25")

        // `label` is what distinguishes this record from the ch. 3 greedy
        // baseline — every other field is identical (the CoT suffix is not a
        // PromptVariant), so without it the CoT record would shadow the plain
        // baseline for `Baselines.latest` consumers.
        let record = BaselineRecord(
            backend: .coreAI_qwen3_0_6b_base,
            dataset: "dev25",
            sampling: .greedy,
            promptVariant: .bookDefault,
            label: "cot",
            accuracy: report.accuracy,
            avgResponseLength: report.avgResponseLength,
            recordedAt: Date())
        _ = try Baselines.record(record)

        let after = try Baselines.records(backend: .coreAI_qwen3_0_6b_base, dataset: "dev25")
        #expect(after.count == prior.count + 1, "exactly one new record appended")
        #expect(Array(after.prefix(prior.count)) == prior,
                "existing baselines (e.g. the ch. 3 greedy one, if present) persist unchanged, oldest first")
        #expect(after.last?.accuracy == report.accuracy,
                "the appended record carries the CoT run's accuracy")
        #expect(after.last?.avgResponseLength == report.avgResponseLength,
                "the appended record carries the CoT run's mean response length")
        #expect(after.last?.label == "cot",
                "the appended record is retrievable AS the CoT run, not mistakable for the greedy baseline")
    }

    // MARK: - Exercise 4.2 (plan Ch04 exercises)

    /// Sweep T ∈ {0.6, 0.8, 1.0} × p ∈ {0.9, 0.95} on dev25 — one report per
    /// grid cell, each carrying the resolved sampling spec for its cell.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func temperatureTopPSweepDev25() async throws {
        let problems = try MathDataset.dev25()
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let backend = try CoreAIBackend(bundleURL: bundleURL)
        let harness = EvalHarness()

        let temperatures: [Double] = [0.6, 0.8, 1.0]
        let topPs: [Double] = [0.9, 0.95]
        var reports: [EvalReport] = []

        for t in temperatures {
            for p in topPs {
                let report = try await harness.run(
                    backend: backend,
                    problems: problems,
                    dataset: "dev25",
                    sampling: .sampled(temperature: t, topP: p, seed: 0))
                #expect(report.rows.count == problems.count, "cell T=\(t) p=\(p): covers dev25")
                #expect(report.sampling.mode == SamplingSpec.Mode.sampled(temperature: t, topP: p),
                        "cell T=\(t) p=\(p): report carries its own cell's sampling spec")
                reports.append(report)
            }
        }
        #expect(reports.count == temperatures.count * topPs.count,
                "one report per grid cell (6 total)")
    }

    // MARK: - Exercise 4.3 (appendix B, printed p. 321)

    /// First-appearance tiebreak: "if the sampled results are 1, 3, 5, 3, 5,
    /// the function would return 3" (appendix B, p. 321); the exercise
    /// statement's own example [13, 15, 13, 15, 16] → 13. (Exercise settings:
    /// sample size 3, T=0.9, p=0.9 — the vote rule itself is pure and tested
    /// here as a unit.)
    @Test(.tags(.unit))
    func firstAppearanceTiebreakBreaksTies() throws {
        let exercise = try MajorityVote.winner(
            ["13", "15", "13", "15", "16"], tiebreak: .firstAppearance)
        #expect(exercise.winner == "13", "[13,15,13,15,16]: 13 and 15 tie at 2; 13 appeared first")
        #expect(exercise.counts["13"] == 2)
        #expect(exercise.counts["15"] == 2)

        let bookExample = try MajorityVote.winner(
            ["1", "3", "5", "3", "5"], tiebreak: .firstAppearance)
        #expect(bookExample.winner == "3", "[1,3,5,3,5]: 3 and 5 tie at 2; 3 appeared first (p. 321)")
    }

    // MARK: - Exercise 4.4 (plan Ch04 exercises)

    /// Early stop once one answer's count EXCEEDS k/2 (strict majority — 3 of
    /// k=5): the remaining samples cannot change the winner. Note: the plan's
    /// inline example "[83,83,7,…] → 3 of 5" is arithmetically inconsistent
    /// with its own "exceeds k/2" rule (after [83,83,7] the leader holds only
    /// 2 ≤ 5/2); we implement the stated rule and cover both shapes below.
    @Test(.tags(.unit))
    func earlyStopAfterMajority() async throws {
        let config = SelfConsistencyConfig(k: 5, earlyStopOnMajority: true)
        let runner = SelfConsistencyRunner(config: config)
        let question = "What is the answer?"

        // Case A: [83, 83, 83, 7, 7] — 83 reaches 3 > 5/2 after sample 3.
        let mockA = MockTextGenerator(script: [
            "\\boxed{83}", "\\boxed{83}", "\\boxed{83}", "\\boxed{7}", "\\boxed{7}",
        ])
        let resultA = try await runner.run(question: question, generator: mockA)
        #expect(resultA.generationsRequested == 3,
                "case A [83,83,83,7,7]: stop after 3 — 83 holds a strict majority")
        #expect(mockA.requestCount == 3, "case A: only 3 of 5 generations actually requested")

        // Case B: [83, 83, 7, 83, 7] — 83 reaches 3 only after sample 4.
        let mockB = MockTextGenerator(script: [
            "\\boxed{83}", "\\boxed{83}", "\\boxed{7}", "\\boxed{83}", "\\boxed{7}",
        ])
        let resultB = try await runner.run(question: question, generator: mockB)
        #expect(resultB.generationsRequested == 4,
                "case B [83,83,7,83,7]: majority arrives at sample 4")
        #expect(mockB.requestCount == 4, "case B: only 4 of 5 generations actually requested")
    }
}

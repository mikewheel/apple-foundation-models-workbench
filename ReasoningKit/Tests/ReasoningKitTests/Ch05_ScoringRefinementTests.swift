import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 5 — Inference-time scaling via self-refinement (book pp. 136–178).
///
/// Two scorers (heuristic §5.2, model-confidence logprob §5.4), then the §5.7
/// critique→refine loop with the Listing 5.12 accept rule. Track A never gets
/// logprob scoring — that asymmetry is a finding, not a bug (ch. 5 amendment).
/// Plan section: REASONING_MODEL_TDD_PLAN.md, "Chapter 5" (lines 263–290).
@Suite("Chapter 5 — Scoring + self-refinement")
struct Ch05_ScoringRefinementTests {

    // MARK: - Helpers

    /// Builds one synthetic "logits" row that is already a log-probability
    /// distribution (values are ln p, so softmax is the identity in spirit):
    /// `row[hot] = ln(p)`, and the remaining `vocab - 1` entries share the
    /// leftover mass equally (`ln((1-p)/(vocab-1))`), so exp-sum is exactly 1.
    private static func logProbRow(vocab: Int, hot: Int, p: Double) -> [Double] {
        var row = [Double](repeating: log((1.0 - p) / Double(vocab - 1)), count: vocab)
        row[hot] = log(p)
        return row
    }

    // MARK: - Heuristic scorer (book §5.2)

    /// Plan ch. 5 test 1; book §5.2. Tiered extraction bonuses: a cleanly
    /// boxed answer (`boxedBonus` 2.0) outranks a bare extractable number
    /// (`bareNumberBonus` 1.0), which outranks unparseable prose (nothing).
    /// All three answers are exactly 25 characters, so the brevity term
    /// cancels and the tier alone must decide the ordering.
    @Test(.tags(.unit))
    func heuristicPrefersBoxedOverBareNumber() async throws {
        let boxed = "The result is \\boxed{42}."   // 25 chars, cleanly boxed
        let bare = "The result is 42 indeed.."     // 25 chars, bare extractable number
        let prose = "There is no numeral here."    // 25 chars, unparseable

        try #require(boxed.count == bare.count && bare.count == prose.count,
                     "test precondition: equal lengths so brevity cancels exactly")

        let scorer = HeuristicScorer()
        let question = "What is 6 * 7?"
        let boxedScore = try await scorer.score(question: question, answer: boxed)
        let bareScore = try await scorer.score(question: question, answer: bare)
        let proseScore = try await scorer.score(question: question, answer: prose)

        #expect(boxedScore > bareScore,
                "boxed answer must score strictly above a bare number of equal length")
        #expect(bareScore > proseScore,
                "bare extractable number must score strictly above unparseable prose of equal length")
    }

    /// Plan ch. 5 test 2; book §5.2. Brevity term `1.5 * exp(-len/500)`
    /// breaks ties *within* a tier: two boxed answers, ~100 vs ~1000 chars,
    /// shorter strictly higher. The brevity-induced gap is bounded by
    /// `HeuristicScorer.brevityWeight` (1.5), so brevity alone can never
    /// outrank the full `boxedBonus` (2.0) a boxed answer holds over
    /// unparseable prose — though at extreme length differences it CAN exceed
    /// the 1.0 box-vs-bare-number gap; the assertions below pin only the
    /// claims that hold.
    @Test(.tags(.unit))
    func heuristicBrevityBreaksTies() async throws {
        let shortAnswer = String(repeating: "a", count: 90) + " \\boxed{7}"   // 100 chars
        let longAnswer = String(repeating: "a", count: 990) + " \\boxed{7}"   // 1000 chars
        try #require(shortAnswer.count == 100 && longAnswer.count == 1000)

        let scorer = HeuristicScorer()
        let question = "What is 3 + 4?"
        let shortScore = try await scorer.score(question: question, answer: shortAnswer)
        let longScore = try await scorer.score(question: question, answer: longAnswer)

        #expect(shortScore > longScore,
                "within the boxed tier the shorter answer must win on brevity")
        #expect(shortScore - longScore <= HeuristicScorer.brevityWeight + 1e-9,
                "brevity-induced gap must never exceed brevityWeight (1.5)")
    }

    // MARK: - Logprob scorer math (book §5.4)

    /// Plan ch. 5 test 3; book §5.4. This test exists to catch the
    /// `promptLen-1` shift: positions `promptLen-1` … `end-1` predict tokens
    /// `promptLen` … `end`. Vocab 5, tokens [0,1,2,3,4], promptLength 2, so
    /// the answer is tokens 2,3,4 and the correct reads are row1[2], row2[3],
    /// row3[4]. Row 0 is POISONED (row0[2] = ln 0.9) so any off-by-one shift
    /// changes the result instead of silently agreeing.
    @Test(.tags(.unit))
    func logprobIndexingOnSyntheticLogits() throws {
        let vocab = 5
        let tokens = [0, 1, 2, 3, 4]
        let promptLength = 2

        // Row i holds next-token log-probs after consuming tokens[0...i];
        // every row's exp-sum is exactly 1.
        let rows: [[Double]] = [
            Self.logProbRow(vocab: vocab, hot: 2, p: 0.9),    // row0: poison for shifted reads
            Self.logProbRow(vocab: vocab, hot: 2, p: 0.5),    // row1 predicts token 2
            Self.logProbRow(vocab: vocab, hot: 3, p: 0.25),   // row2 predicts token 3
            Self.logProbRow(vocab: vocab, hot: 4, p: 0.125),  // row3 predicts token 4
        ]

        let perToken = try TeacherForcedScoring.answerTokenLogprobs(
            allPositionLogits: rows,
            tokens: tokens,
            promptLength: promptLength)

        try #require(perToken.count == 3, "one logprob per answer token (tokens 2,3,4)")
        #expect(abs(perToken[0] - log(0.5)) < 1e-9, "answer token 2 read from row1")
        #expect(abs(perToken[1] - log(0.25)) < 1e-9, "answer token 3 read from row2")
        #expect(abs(perToken[2] - log(0.125)) < 1e-9, "answer token 4 read from row3")

        // (ln 0.5 + ln 0.25 + ln 0.125) / 3 == ln 0.25
        let mean = try TeacherForcedScoring.meanLogprob(perToken)
        #expect(abs(mean - (-1.3862943611198906)) < 1e-9,
                "mean answer logprob must equal ln(0.25) to 1e-9")
    }

    /// Plan ch. 5 test 4. Ties chapter 5's length-normalized mean to chapter
    /// 6's sequence-level sum on the same synthetic per-token vector:
    /// mean × count == sum (the RL loss must NOT length-normalize — book ch. 6).
    @Test(.tags(.unit))
    func logprobMeanTimesLengthEqualsSum() throws {
        let perToken = [log(0.5), log(0.25), log(0.125)]

        let mean = try TeacherForcedScoring.meanLogprob(perToken)
        let sum = try TeacherForcedScoring.summedLogprob(perToken)

        #expect(abs(mean * Double(perToken.count) - sum) < 1e-9,
                "meanLogprob(x) * count must equal summedLogprob(x)")
    }

    /// Plan ch. 5 test 5; ch. 5 amendment. Requesting `.logprob` scoring on a
    /// Track-A-shaped backend (no `.logprobScoring` capability) must throw
    /// `CapabilityError.logprobUnsupported` — never silently degrade. Red
    /// today: the stub throws `ReasoningKitError.unimplemented`, which is not
    /// the expected error; goes green only when the real gate is implemented.
    @Test(.tags(.unit))
    func logprobScorerCapabilityGated() {
        #expect(throws: CapabilityError.logprobUnsupported) {
            _ = try ScorerFactory.make(.logprob, backend: TrackAStubGenerator())
        }
    }

    /// Plan ch. 5 test 6. Parity: teacher-forced mean answer logprob on the
    /// device artifact vs. the Mac-recorded golden (logprob_golden.json),
    /// |device − golden| < 1e-2 (quantized-graph tolerance; tighten if the
    /// observed drift is smaller). Pins `answerTokenLogprobs` + `meanLogprob`
    /// directly against the fixture's (prompt, answer) pair.
    @Test(
        .tags(.device, .parity),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)),
        .enabled(if: Fixtures.exists("logprob_golden.json"),
                 Fixtures.skipMessage("logprob_golden.json")))
    func deviceLogprobMatchesMacGolden() async throws {
        let golden = try Fixtures.load(LogprobGoldenFixture.self, from: "logprob_golden.json")

        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let model = try CoreAIBackend(bundleURL: bundleURL, id: .coreAI_qwen3_0_6b_base)

        let promptTokens = try model.tokenizer.encode(golden.prompt)
        let answerTokens = try model.tokenizer.encode(golden.answer)
        let perToken = try await model.answerTokenLogprobs(prompt: promptTokens, answer: answerTokens)
        let deviceMean = try TeacherForcedScoring.meanLogprob(perToken)

        #expect(abs(deviceMean - golden.meanLogprob) < 1e-2,
                "device mean answer logprob must match the Mac golden within 1e-2")
    }

    // MARK: - Critique / refine prompts (book §5.7, Listings 5.10–5.11)

    /// Plan ch. 5 test 7; R6 pin of book §5.7. Snapshot of Listing 5.10
    /// (`make_critique_prompt`, printed p. 169) and Listing 5.11
    /// (`make_refine_prompt`, printed p. 170), transcribed verbatim. The
    /// labels differ deliberately — "Draft answer:" in the critique prompt vs
    /// "Previous answer:" in the refine prompt — the asymmetry is the book's.
    /// No trailing newline after the final label. Expected GREEN today.
    @Test(.tags(.unit))
    func criticAndRefinePromptsContainSlots() {
        let critique = PromptTemplates.critique(question: "Q1", draft: "D1")
        let expectedCritique = """
        You are a meticulous reviewer. Identify logical errors, missing steps, or arithmetic mistakes. If the answer seems correct, say so briefly. Then propose a concise plan to fix issues.

        Question:
        Q1

        Draft answer:
        D1

        Write a short critique and bullet-point fix plan (under ~120 words).
        Critique:
        """
        #expect(critique == expectedCritique, "Listing 5.10 critique prompt must match verbatim")
        #expect(critique.contains("Q1"), "critique prompt embeds the question slot")
        #expect(critique.contains("D1"), "critique prompt embeds the draft slot")

        let refine = PromptTemplates.refine(question: "Q1", draft: "D1", critique: "C1")
        let expectedRefine = """
        Revise the answer using the critique. Keep it concise and end with a final boxed result: \\boxed{ANSWER}

        Question:
        Q1

        Previous answer:
        D1

        Critique:
        C1

        Revised answer:
        """
        #expect(refine == expectedRefine, "Listing 5.11 refine prompt must match verbatim")
        #expect(refine.contains("Q1"), "refine prompt embeds the question slot")
        #expect(refine.contains("D1"), "refine prompt embeds the draft slot")
        #expect(refine.contains("C1"), "refine prompt embeds the critique slot")
    }

    // MARK: - Refinement loop (book §5.7, Listing 5.12)

    /// Plan ch. 5 test 8; book Listing 5.12 (printed p. 174). Accept rule is
    /// `revised_score >= current_score` — ties are accepted. The scripted
    /// scores avoid ties: draft −1.2 → revision1 −0.4 (improvement, accept),
    /// then revision2 −0.9 < −0.4 (regression, reject). Final answer is
    /// revision1, and the history still records the rejected revision2 —
    /// keeping rejected revisions is the point.
    @Test(.tags(.unit))
    func refinementAcceptsOnlyImprovement() async throws {
        let draft = "Draft: the answer is \\boxed{12}"
        let critique1 = "Critique 1: arithmetic slip in the last step."
        let revision1 = "Revision 1: the answer is \\boxed{14}"
        let critique2 = "Critique 2: consider re-deriving the sum."
        let revision2 = "Revision 2: the answer is \\boxed{9}"

        let generator = MockTextGenerator(script: [draft, critique1, revision1, critique2, revision2])
        let scorer = MockScorer(script: [-1.2, -0.4, -0.9]) // scores draft, revision1, revision2

        let runner = SelfRefinementRunner(config: RefinementConfig(iterations: 2, scorer: .heuristic))
        let outcome = try await runner.run(question: "Q", generator: generator, scorer: scorer)

        #expect(outcome.finalAnswer == revision1,
                "revision1 improved the score and revision2 regressed, so revision1 is final")
        try #require(outcome.steps.count == 2, "one RefinementStep per critique/refine round")
        #expect(outcome.steps[0].accepted == true, "step 0: −0.4 >= −1.2 → accepted")
        #expect(outcome.steps[1].accepted == false, "step 1: −0.9 < −0.4 → rejected")
        #expect(outcome.steps[1].revision == revision2,
                "history must record the rejected revision verbatim")
    }

    /// Plan ch. 5 test 9. iterations=2 must cost exactly 5 generator calls:
    /// 1 draft + 2 × (critique + refine) — no hidden extra sampling.
    @Test(.tags(.unit))
    func refinementIterationBudgetRespected() async throws {
        let generator = MockTextGenerator(script: [
            "Draft: \\boxed{1}",
            "Critique A",
            "Revision A: \\boxed{2}",
            "Critique B",
            "Revision B: \\boxed{3}",
        ])
        let scorer = MockScorer(script: [-1.2, -0.4, -0.9])

        let runner = SelfRefinementRunner(config: RefinementConfig(iterations: 2, scorer: .heuristic))
        _ = try await runner.run(question: "Q", generator: generator, scorer: scorer)

        #expect(generator.requestCount == 5,
                "iterations=2 → exactly 1 draft + 2 × (critique + refine) = 5 requests")
    }

    /// Plan ch. 5 test 10. One MATH problem through the full §5.7 loop on
    /// both tracks: Track A (Apple FM) with the heuristic scorer — `.logprob`
    /// is capability-gated there — and Track B (Core AI base artifact) with
    /// the logprob scorer. The outcome must carry per-iteration scores in its
    /// steps, and a RunLogger entry must be persisted per track.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func selfRefinementEndToEndBothTracks() async throws {
        let problem = try #require(try MathDataset.dev25().first, "dev25 must be bundled")

        // Track A: heuristic scorer (the only capability-honest choice there).
        let runnerA = SelfRefinementRunner(config: RefinementConfig(iterations: 2, scorer: .heuristic))
        let outcomeA = try await runnerA.run(
            question: problem.problem,
            generator: AppleFMBackend(),
            scorer: HeuristicScorer())
        #expect(!outcomeA.steps.isEmpty, "Track A outcome must carry per-iteration steps")
        #expect(outcomeA.steps.allSatisfy { $0.score.isFinite },
                "Track A: every refinement step must record a finite score")

        let logURLA = try await RunLogger.shared.log(RunLogEntry(
            label: "ch05.selfRefinement.trackA",
            backend: .appleFM,
            timestamp: Date(),
            text: outcomeA.finalAnswer,
            tokenCount: nil,
            wallTime: 0,
            tokensPerSecond: nil,
            sampling: .greedy))
        #expect(FileManager.default.fileExists(atPath: logURLA.path),
                "Track A run log entry must be persisted")

        // Track B: logprob scorer over the open-weights artifact.
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let model = try CoreAIBackend(bundleURL: bundleURL, id: .coreAI_qwen3_0_6b_base)
        let runnerB = SelfRefinementRunner(config: RefinementConfig(iterations: 2, scorer: .logprob))
        let outcomeB = try await runnerB.run(
            question: problem.problem,
            generator: model,
            scorer: LogprobScorer(model: model))
        #expect(!outcomeB.steps.isEmpty, "Track B outcome must carry per-iteration steps")
        #expect(outcomeB.steps.allSatisfy { $0.score.isFinite },
                "Track B: every refinement step must record a finite score")

        let logURLB = try await RunLogger.shared.log(RunLogEntry(
            label: "ch05.selfRefinement.trackB",
            backend: .coreAI_qwen3_0_6b_base,
            timestamp: Date(),
            text: outcomeB.finalAnswer,
            tokenCount: nil,
            wallTime: 0,
            tokensPerSecond: nil,
            sampling: .greedy))
        #expect(FileManager.default.fileExists(atPath: logURLB.path),
                "Track B run log entry must be persisted")
    }

    // MARK: - Exercises 5.1–5.5

    /// Exercises 5.1/5.3 (plan ch. 5 exercises). A 2–2 vote tie between "13"
    /// and "15" resolves by the injected `tiebreakScorer` instead of the
    /// configured `Tiebreak`: the scorer favors "15", so "15"'s vote key wins.
    /// The MockScorer script alternates low/high so "15" scores higher whether
    /// the implementation scores per sample (order 13,15,13,15) or once per
    /// tied key (first-appearance order 13,15).
    @Test(.tags(.unit))
    func scorerTiebreakResolvesVoteTie() async throws {
        let generator = MockTextGenerator(script: [
            "\\boxed{13}",
            "\\boxed{15}",
            "\\boxed{13}",
            "\\boxed{15}",
        ])
        let scorer = MockScorer(script: [0.1, 0.9, 0.1, 0.9])

        let runner = SelfConsistencyRunner(config: SelfConsistencyConfig(k: 4))
        let result = try await runner.run(
            question: "Tie question",
            generator: generator,
            tiebreakScorer: scorer)

        let key13 = try MajorityVote.voteKey("\\boxed{13}")
        let key15 = try MajorityVote.voteKey("\\boxed{15}")
        #expect(result.counts[key13] == 2, "scripted vote must be a genuine 2–2 tie")
        #expect(result.counts[key15] == 2, "scripted vote must be a genuine 2–2 tie")
        #expect(result.winner == key15, "the scorer favors \"15\", so its vote key must win the tie")
    }

    /// Exercises 5.2/5.4 (plan ch. 5 exercises). Best-of-N over scripted
    /// candidates returns the index of the maximum score and that score.
    @Test(.tags(.unit))
    func bestOfNSelectsMaxScore() async throws {
        let candidates = [
            "Candidate A: \\boxed{3}",
            "Candidate B: \\boxed{5}",
            "Candidate C: \\boxed{4}",
        ]
        let scorer = MockScorer(script: [-2.0, -0.5, -1.0])

        let selection = try await BestOfN.select(
            candidates: candidates,
            question: "Q",
            scorer: scorer)

        #expect(selection.index == 1, "candidate B carries the max scripted score")
        #expect(abs(selection.score - (-0.5)) < 1e-12, "returned score must be the max score itself")
    }

    /// Exercises 5.2/5.4, device leg (plan ch. 5 exercises). Best-of-N (N=3)
    /// on one dev25 problem, once per scorer kind — heuristic, and logprob on
    /// Track B (the only track that honestly has it). Each scorer must yield
    /// a selection and a persisted run-log entry. Candidates are sampled with
    /// fixed distinct seeds (ch. 5 amendment: seeds replace CPU pinning).
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
                 TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)))
    func bestOfNDev25PerScorer() async throws {
        let problem = try #require(try MathDataset.dev25().first, "dev25 must be bundled")

        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let model = try CoreAIBackend(bundleURL: bundleURL, id: .coreAI_qwen3_0_6b_base)

        // N=3 candidates, fixed distinct seeds for re-runnability.
        var candidates: [String] = []
        for i in 0..<3 {
            let result = try await model.generate(GenerationRequest(
                prompt: PromptTemplates.mathBoxed(question: problem.problem),
                sampling: .sampled(temperature: 0.8, topP: 0.9, seed: UInt64(i + 1)),
                maxNewTokens: 512))
            candidates.append(result.text)
        }

        let scorers: [(kind: ScorerKind, scorer: any AnswerScorer)] = [
            (.heuristic, HeuristicScorer()),
            (.logprob, LogprobScorer(model: model)),
        ]
        for (kind, scorer) in scorers {
            let selection = try await BestOfN.select(
                candidates: candidates,
                question: problem.problem,
                scorer: scorer)
            #expect((0..<candidates.count).contains(selection.index),
                    "\(kind.rawValue): selection must index a real candidate")
            #expect(selection.score.isFinite,
                    "\(kind.rawValue): selection must carry a finite score")

            let logURL = try await RunLogger.shared.log(RunLogEntry(
                label: "ch05.bestOfN.\(kind.rawValue)",
                backend: .coreAI_qwen3_0_6b_base,
                timestamp: Date(),
                text: candidates[selection.index],
                tokenCount: nil,
                wallTime: 0,
                tokensPerSecond: nil,
                sampling: .greedy))
            #expect(FileManager.default.fileExists(atPath: logURL.path),
                    "\(kind.rawValue): run log entry must be persisted")
        }
    }

    /// Exercise 5.5 (plan ch. 5 exercises). Experiment configs must round-trip
    /// `scorer: .heuristic` through Codable, and decoding must reject garbage
    /// scorer values rather than defaulting. Likely GREEN today (Codable pin).
    @Test(.tags(.unit))
    func refinementConfigParsesHeuristicScorer() throws {
        let config = RefinementConfig(iterations: 2, scorer: .heuristic)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(RefinementConfig.self, from: data)

        #expect(decoded == config, "RefinementConfig must round-trip through JSON")
        #expect(decoded.scorer == .heuristic)
        #expect(decoded.iterations == 2)

        let json = try #require(String(data: data, encoding: .utf8))
        let garbage = json.replacingOccurrences(of: "heuristic", with: "banana")
        try #require(garbage != json, "sanity: the scorer raw value must appear in the encoded JSON")
        #expect(throws: (any Error).self, "decoding a garbage scorer value must throw, not default") {
            _ = try JSONDecoder().decode(RefinementConfig.self, from: Data(garbage.utf8))
        }
    }
}

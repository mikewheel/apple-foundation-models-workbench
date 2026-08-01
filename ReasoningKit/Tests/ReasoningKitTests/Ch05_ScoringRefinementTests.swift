import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 5 — Inference-time scaling via self-refinement (book pp. 136–178).
///
/// The heuristic scorer (§5.2) and the §5.7 critique→refine loop with the
/// Listing 5.12 accept rule both run on Apple's shipped model: they read only
/// text. The book's second scorer — model confidence via teacher-forced mean
/// logprob (§5.4) — does not, because Foundation Models exposes no per-token
/// probabilities. Its absence is tested rather than ignored: requesting it must
/// throw `CapabilityError.logprobUnsupported`.
@Suite("Chapter 5 — Scoring + self-refinement")
struct Ch05_ScoringRefinementTests {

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

    // MARK: - Scorer capability boundary (book §5.4)

    /// Plan ch. 5 test 5. Requesting `.logprob` scoring on a backend without
    /// the `.logprobScoring` capability (i.e. any backend here) must throw
    /// `CapabilityError.logprobUnsupported` — never silently degrade. Red
    /// today: the stub throws `ReasoningKitError.unimplemented`, which is not
    /// the expected error; goes green only when the real gate is implemented.
    @Test(.tags(.unit))
    func logprobScorerCapabilityGated() {
        #expect(throws: CapabilityError.logprobUnsupported) {
            _ = try ScorerFactory.make(.logprob, backend: CapabilityStubGenerator())
        }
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
    /// Apple's shipped model with the heuristic scorer. The outcome must carry
    /// per-iteration scores in its steps, and a RunLogger entry must persist.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)))
    func selfRefinementEndToEnd() async throws {
        let problem = try #require(try MathDataset.dev25().first, "dev25 must be bundled")

        // The heuristic scorer is the only capability-honest choice here:
        // `.logprob` would throw (see logprobScorerCapabilityGated).
        let runner = SelfRefinementRunner(config: RefinementConfig(iterations: 2, scorer: .heuristic))
        let outcome = try await runner.run(
            question: problem.problem,
            generator: AppleFMBackend(),
            scorer: HeuristicScorer())
        #expect(!outcome.steps.isEmpty, "outcome must carry per-iteration steps")
        #expect(outcome.steps.allSatisfy { $0.score.isFinite },
                "every refinement step must record a finite score")

        let logURL = try await RunLogger.shared.log(RunLogEntry(
            label: "ch05.selfRefinement",
            backend: .appleFM,
            timestamp: Date(),
            text: outcome.finalAnswer,
            tokenCount: nil,
            wallTime: 0,
            tokensPerSecond: nil,
            sampling: .greedy))
        #expect(FileManager.default.fileExists(atPath: logURL.path),
                "run log entry must be persisted")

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

    /// Exercise 5.2, device leg (plan ch. 5 exercises). Best-of-N (N=3) on one
    /// dev25 problem with the heuristic scorer — the book's Exercise 5.4
    /// logprob variant has no counterpart here. The run must yield a selection
    /// and a persisted run-log entry. Candidates are sampled with
    /// fixed distinct seeds (ch. 5 amendment: seeds replace the book's CPU
    /// pinning as the reproducibility handle).
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)))
    func bestOfNDev25() async throws {
        let problem = try #require(try MathDataset.dev25().first, "dev25 must be bundled")
        let backend = AppleFMBackend()

        // N=3 candidates, fixed distinct seeds for re-runnability. Seeds are
        // the reproducibility handle Foundation Models does give us.
        var candidates: [String] = []
        for i in 0..<3 {
            let result = try await backend.generate(GenerationRequest(
                prompt: PromptTemplates.mathBoxed(question: problem.problem),
                sampling: .sampled(temperature: 0.8, topP: 0.9, seed: UInt64(i + 1)),
                maxNewTokens: 512))
            candidates.append(result.text)
        }

        let selection = try await BestOfN.select(
            candidates: candidates,
            question: problem.problem,
            scorer: HeuristicScorer())
        #expect((0..<candidates.count).contains(selection.index),
                "selection must index a real candidate")
        #expect(selection.score.isFinite, "selection must carry a finite score")

        let logURL = try await RunLogger.shared.log(RunLogEntry(
            label: "ch05.bestOfN.heuristic",
            backend: .appleFM,
            timestamp: Date(),
            text: candidates[selection.index],
            tokenCount: nil,
            wallTime: 0,
            tokensPerSecond: nil,
            sampling: .greedy))
        #expect(FileManager.default.fileExists(atPath: logURL.path),
                "run log entry must be persisted")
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

    // MARK: - Definition of done

    /// **The project's definition of done.** Stacking the book's inference-time
    /// techniques on Apple's shipped model must beat that same model answering
    /// plain — strictly, on dev25, against the recorded greedy baseline.
    ///
    /// Every technique in scope runs here in one place: chain-of-thought
    /// prompting (ch. 4), self-consistency voting over k seeded samples
    /// (ch. 4), best-of-N under the heuristic scorer (ch. 5), and the
    /// critique→refine loop (ch. 5). The assertion is on the *best* of them,
    /// because the question this project asks is not "does technique X help"
    /// but "how much is in there at all".
    ///
    /// It is red until it isn't, and it is allowed to stay red: a well-run
    /// experiment that finds nothing is a real answer, and the honest way to
    /// record that outcome is to leave this failing and write up why. What is
    /// NOT allowed is deleting it to make the suite green — hence `.milestone`.
    ///
    /// The per-technique reports it writes are the actual deliverable; this
    /// assertion is just the headline.
    @Test(
        .tags(.device, .heavy, .milestone),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage))
    )
    func techniqueLadderBeatsGreedyBaselineOnDev25() async throws {
        let baseline = try #require(
            try Baselines.latest(backend: .appleFM, dataset: "dev25"),
            "record the greedy dev25 baseline first (Ch03 baselineIsRecordedOnce)")

        let problems = try MathDataset.dev25()
        let backend = AppleFMBackend()
        let harness = EvalHarness()

        // Rung 1 — chain-of-thought: same template plus the book's p. 100 suffix.
        let cot = try await harness.run(
            backend: backend,
            problems: problems,
            dataset: "dev25",
            sampling: .greedy,
            cotSuffix: true)

        // Rungs 2–4 — techniques that resolve a single answer per problem from
        // several generations, graded with the same ch. 3 verifier the harness
        // uses so the accuracies are directly comparable to the baseline.
        let selfConsistency = SelfConsistencyRunner(
            config: SelfConsistencyConfig(k: 5, baseSeed: 0, tiebreak: .firstAppearance))
        let scorer = HeuristicScorer()

        var scAccuracy = 0.0, bestOfNAccuracy = 0.0, refineAccuracy = 0.0
        for problem in problems {
            let question = problem.problem

            let vote = try await selfConsistency.run(question: question, generator: backend)
            if let winner = vote.winner,
               try Grader.gradeAnswer(modelAnswer: winner, groundTruth: problem.answer) {
                scAccuracy += 1
            }

            let candidates = vote.samples.map(\.text)
            let pick = try await BestOfN.select(
                candidates: candidates, question: question, scorer: scorer)
            if try Grader.gradeAnswer(
                modelAnswer: candidates[pick.index], groundTruth: problem.answer) {
                bestOfNAccuracy += 1
            }

            let refined = try await SelfRefinementRunner(
                config: RefinementConfig(iterations: 1, scorer: .heuristic)
            ).run(question: question, generator: backend, scorer: scorer)
            if try Grader.gradeAnswer(
                modelAnswer: refined.finalAnswer, groundTruth: problem.answer) {
                refineAccuracy += 1
            }
        }
        let n = Double(problems.count)
        let ladder: [(name: String, accuracy: Double)] = [
            ("chain-of-thought", cot.accuracy),
            ("self-consistency k=5", scAccuracy / n),
            ("best-of-5 heuristic", bestOfNAccuracy / n),
            ("self-refinement x1", refineAccuracy / n),
        ]
        for rung in ladder {
            #expect(rung.accuracy >= 0.0 && rung.accuracy <= 1.0,
                    "\(rung.name): accuracy must be a valid fraction")
        }

        let best = try #require(ladder.max(by: { $0.accuracy < $1.accuracy }))
        #expect(best.accuracy > baseline.accuracy,
                """
                no technique beat the plain greedy baseline on dev25 \
                (baseline \(baseline.accuracy), best \(best.name) \(best.accuracy)). \
                Rungs: \(ladder.map { "\($0.name)=\($0.accuracy)" }.joined(separator: ", "))
                """)
    }
}

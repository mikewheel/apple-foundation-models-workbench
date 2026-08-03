import Foundation
import Testing
@testable import ReasoningKit

/// The app-facing comparison layer: baseline arm vs enhanced arm over a
/// dataset, streaming progress, honest metrics. Mock-driven — these are
/// wiring tests (the techniques themselves are specced by the chapter
/// suites); they pin what the demo app relies on.
@Suite("Comparison engine — baseline vs enhanced")
struct ComparisonEngineTests {

    private static func problem(_ id: String, answer: String) -> MathProblem {
        MathProblem(
            problem: "What is $1+1$?",
            answer: answer,
            solution: "Add.",
            level: 1,
            subject: "arith",
            uniqueID: id)
    }

    /// Collects every event from a run.
    private static func collect(
        _ engine: ComparisonEngine,
        problems: [MathProblem],
        config: TechniqueConfig
    ) async throws -> (events: [ComparisonEvent], run: ComparisonRun) {
        var events: [ComparisonEvent] = []
        var finished: ComparisonRun?
        for try await event in engine.run(problems: problems, dataset: "test", config: config) {
            events.append(event)
            if case .finished(let run) = event { finished = run }
        }
        let run = try #require(finished, "run must end with a .finished event")
        return (events, run)
    }

    /// Both arms answer; the enhanced arm's CoT prompt must actually reach
    /// the generator, and per-arm verdicts grade independently.
    @Test(.tags(.unit))
    func baselineAndEnhancedArmsGradeIndependently() async throws {
        // Script: baseline answers wrong, enhanced (CoT single-shot) right.
        let mock = MockTextGenerator(script: ["\\boxed{3}", "Step by step... \\boxed{2}"])
        let engine = ComparisonEngine(generator: mock)
        var config = TechniqueConfig(
            cotEnabled: true,
            selfConsistencyEnabled: false,
            bestOfNEnabled: false,
            refinementEnabled: false)
        config.cotPrompt = "Think very hard."

        let (events, run) = try await Self.collect(
            engine, problems: [Self.problem("p1", answer: "2")], config: config)

        #expect(run.rows.count == 1)
        let row = try #require(run.rows.first)
        #expect(row.baseline.verdict == .incorrect, "baseline boxed 3 vs truth 2")
        #expect(row.enhanced.verdict == .correct, "enhanced boxed 2 vs truth 2")
        #expect(run.baselineAccuracy == 0.0)
        #expect(run.enhancedAccuracy == 1.0)

        // Request 1 = baseline (plain template, greedy); request 2 = enhanced
        // (same template + the *edited* CoT suffix).
        let prompts = mock.recordedRequests.map(\.prompt)
        try #require(prompts.count == 2)
        #expect(!prompts[0].contains("Think very hard."), "baseline arm must not get the CoT suffix")
        #expect(prompts[1].hasSuffix("\n\nThink very hard."),
                "enhanced arm must append the configured CoT wording after a blank line")
        #expect(prompts[0].contains("What is $1+1$?"), "template embeds the problem")
        #expect(mock.recordedRequests[0].sampling == .greedy, "baseline is the out-of-the-box greedy call")

        // Event stream shape: started, one row, finished.
        try #require(events.count == 3)
        if case .started(let total) = events[0] { #expect(total == 1) } else { Issue.record("first event must be .started") }
        if case .row(let index, _, let base, let enh) = events[1] {
            #expect(index == 0 && base == 0 && enh == 1)
        } else { Issue.record("second event must be .row") }
    }

    /// Self-consistency drives k seeded sampled requests through the
    /// generator and the vote decides the enhanced answer.
    @Test(.tags(.unit))
    func selfConsistencyArmVotesAcrossSeededSamples() async throws {
        // Request order: baseline, then k=3 samples (2×"4", 1×"5") → vote 4.
        let mock = MockTextGenerator(
            script: ["\\boxed{9}", "\\boxed{4}", "\\boxed{5}", "\\boxed{4}"])
        let engine = ComparisonEngine(generator: mock)
        let config = TechniqueConfig(
            cotEnabled: false,
            baseSeed: 10,
            selfConsistencyEnabled: true,
            sampleCount: 3,
            tiebreak: .none,
            earlyStopOnMajority: false,
            bestOfNEnabled: false,
            refinementEnabled: false)

        let (_, run) = try await Self.collect(
            engine, problems: [Self.problem("p1", answer: "4")], config: config)

        let row = try #require(run.rows.first)
        #expect(row.enhanced.verdict == .correct, "majority 2–1 for 4")
        #expect(row.enhanced.extractedAnswer == "4")
        #expect(row.baseline.verdict == .incorrect)

        let sampled = mock.recordedRequests.dropFirst() // baseline first
        #expect(sampled.count == 3)
        #expect(sampled.map(\.sampling.seed) == [11, 12, 13],
                "book seed rule base+i+1 must reach the API")
        #expect(run.metrics.modelCalls == 4, "1 baseline + 3 samples")
        #expect(run.rows[0].enhancedTrace.contains { $0.contains("self-consistency") },
                "the trace must say what the pipeline did")
    }

    /// Refinement runs on top of the selected answer: accepted revisions
    /// replace it, and the trace records the round.
    @Test(.tags(.unit))
    func refinementStageRefinesSelectedAnswer() async throws {
        // baseline, draft (enhanced single-shot), critique, revision.
        // Draft is unboxed (heuristic ~1.0 + brevity); revision is boxed
        // (~2.0 + brevity) → accepted under the book's >= rule.
        let mock = MockTextGenerator(script: [
            "\\boxed{7}",
            "the answer might be 6",
            "The draft never boxed its answer.",
            "Final: \\boxed{6}",
        ])
        let engine = ComparisonEngine(generator: mock)
        let config = TechniqueConfig(
            cotEnabled: false,
            selfConsistencyEnabled: false,
            bestOfNEnabled: false,
            refinementEnabled: true,
            refinementIterations: 1)

        let (_, run) = try await Self.collect(
            engine, problems: [Self.problem("p1", answer: "6")], config: config)

        let row = try #require(run.rows.first)
        #expect(row.enhanced.verdict == .correct, "refined answer \\boxed{6} vs truth 6")
        #expect(row.enhancedText == "Final: \\boxed{6}", "accepted revision becomes the enhanced text")
        #expect(row.enhancedTrace.contains { $0.contains("revision accepted") })
        #expect(mock.requestCount == 4, "baseline + draft + critique + revision")

        // The critique/refine prompts are the book's §5.7 templates around the
        // raw question and the current draft.
        let critiquePrompt = mock.recordedRequests[2].prompt
        #expect(critiquePrompt.contains("Draft answer:\nthe answer might be 6"))
        let refinePrompt = mock.recordedRequests[3].prompt
        #expect(refinePrompt.contains("Previous answer:\nthe answer might be 6"))
        #expect(refinePrompt.contains("Critique:\nThe draft never boxed its answer."))
    }

    /// A generator error on one arm becomes that arm's `.error` (or
    /// `.refused`) verdict; the run continues and the metrics stay honest.
    @Test(.tags(.unit))
    func armErrorsBecomeVerdictsNotCrashes() async throws {
        final class FailingSecondCall: TextGenerator, @unchecked Sendable {
            let id: BackendID = .appleFM
            let capabilities: BackendCapabilities = [.sampledDecoding, .seededSampling]
            private let lock = NSLock()
            private var n = 0
            func generate(_ req: GenerationRequest) async throws -> GenerationResult {
                let call: Int = lock.withLock { n += 1; return n }
                if call == 2 { throw ReasoningKitError.refused("guardrail") }
                return GenerationResult(
                    text: "\\boxed{1}", tokenCount: nil, wallTime: 0.001,
                    tokensPerSecond: nil, sampling: req.sampling, backend: id,
                    finishReason: .endOfSequence)
            }
            func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
                AsyncThrowingStream { $0.finish() }
            }
        }

        let engine = ComparisonEngine(generator: FailingSecondCall())
        let config = TechniqueConfig(
            cotEnabled: true,
            selfConsistencyEnabled: false,
            bestOfNEnabled: false,
            refinementEnabled: false)

        let (_, run) = try await Self.collect(
            engine, problems: [Self.problem("p1", answer: "1")], config: config)

        let row = try #require(run.rows.first)
        #expect(row.baseline.verdict == .correct)
        #expect(row.enhanced.verdict == .refused, "a refusal is its own category, never 'wrong' (plan §6.5)")
        #expect(run.enhancedAccuracy == 0.0)
        #expect(!run.interrupted, "a per-arm failure must not end the run")
    }

    /// Runs persist and reload through ComparisonStore, newest first.
    @Test(.tags(.unit))
    func comparisonRunsRoundTripThroughStore() async throws {
        let mock = MockTextGenerator(script: ["\\boxed{2}"])
        let engine = ComparisonEngine(generator: mock)
        let config = TechniqueConfig(
            cotEnabled: false, selfConsistencyEnabled: false,
            bestOfNEnabled: false, refinementEnabled: false)
        let (_, run) = try await Self.collect(
            engine, problems: [Self.problem("store-p1", answer: "2")], config: config)

        let url = try ComparisonStore.save(run)
        defer { ComparisonStore.delete(run) }
        #expect(FileManager.default.fileExists(atPath: url.path))

        let reloaded = ComparisonStore.loadAll()
        let match = try #require(reloaded.first(where: { $0.id == run.id }),
                                 "saved run must reload")
        #expect(match == run, "run must round-trip losslessly (config, rows, metrics)")
        #expect(match.config.summary == "no enhancements")
    }
}

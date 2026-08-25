import Foundation

// The app-facing layer: one configuration describing an "enhanced" pipeline,
// one engine that runs baseline-vs-enhanced over a dataset with streaming
// progress, and one store for finished runs. The techniques themselves are
// the chapter 4/5 machinery; this file only composes them.

/// Everything the demo app lets you mix and match — the tight set of
/// "hyperparameters" the book actually turns, nothing more:
/// prompt wording (§3.9 + the sidebar variant), the CoT suffix (§4.2, p. 100,
/// editable), sampling temperature/top-p/seed (Listing 4.17 defaults),
/// self-consistency k + tie handling + early stop (§4.6, Exercises 4.3/4.4),
/// best-of-N under the heuristic scorer (§5.2, Exercise 5.2), and
/// self-refinement rounds (§5.7).
public struct TechniqueConfig: Codable, Sendable, Equatable {
    // Prompting
    public var promptVariant: PromptVariant
    /// Append a chain-of-thought instruction to the rendered prompt.
    public var cotEnabled: Bool
    /// The CoT wording as a bare instruction (editable in the app; default is
    /// the book's). Stored WITHOUT the separating blank line — the engine
    /// prepends "\n\n" when composing, so a text field never shows leading
    /// whitespace.
    public var cotPrompt: String

    // Sampling (used by self-consistency / best-of-N candidate generation).
    public var temperature: Double
    public var topP: Double
    public var baseSeed: UInt64

    // Self-consistency (§4.6)
    public var selfConsistencyEnabled: Bool
    /// k — number of sampled answers to vote over.
    public var sampleCount: Int
    public var tiebreak: Tiebreak
    public var earlyStopOnMajority: Bool

    // Best-of-N under the heuristic scorer (§5.2). When self-consistency is
    // also on, the scorer instead resolves its vote ties (Exercise 5.1).
    public var bestOfNEnabled: Bool
    public var bestOfN: Int

    // Self-refinement (§5.7)
    public var refinementEnabled: Bool
    public var refinementIterations: Int

    // Budget
    public var maxNewTokens: Int

    public init(
        promptVariant: PromptVariant = .bookDefault,
        cotEnabled: Bool = true,
        cotPrompt: String = PromptTemplates.cotInstruction,
        temperature: Double = 0.8,
        topP: Double = 0.9,
        baseSeed: UInt64 = 0,
        selfConsistencyEnabled: Bool = true,
        sampleCount: Int = 5,
        tiebreak: Tiebreak = .firstAppearance,
        earlyStopOnMajority: Bool = true,
        bestOfNEnabled: Bool = false,
        bestOfN: Int = 3,
        refinementEnabled: Bool = false,
        refinementIterations: Int = 1,
        maxNewTokens: Int = 1024
    ) {
        self.promptVariant = promptVariant
        self.cotEnabled = cotEnabled
        self.cotPrompt = cotPrompt
        self.temperature = temperature
        self.topP = topP
        self.baseSeed = baseSeed
        self.selfConsistencyEnabled = selfConsistencyEnabled
        self.sampleCount = sampleCount
        self.tiebreak = tiebreak
        self.earlyStopOnMajority = earlyStopOnMajority
        self.bestOfNEnabled = bestOfNEnabled
        self.bestOfN = bestOfN
        self.refinementEnabled = refinementEnabled
        self.refinementIterations = refinementIterations
        self.maxNewTokens = maxNewTokens
    }

    /// At least one enhancement beyond the plain baseline call.
    public var anyTechniqueEnabled: Bool {
        cotEnabled || selfConsistencyEnabled || bestOfNEnabled || refinementEnabled
    }

    /// Human-readable one-liner for run lists ("CoT + SC k=5 + refine×1").
    public var summary: String {
        var parts: [String] = []
        if cotEnabled { parts.append("CoT") }
        if selfConsistencyEnabled { parts.append("SC k=\(sampleCount)") }
        if bestOfNEnabled { parts.append(selfConsistencyEnabled ? "scorer tiebreak" : "best-of-\(bestOfN)") }
        if refinementEnabled { parts.append("refine×\(refinementIterations)") }
        if parts.isEmpty { parts.append("no enhancements") }
        if promptVariant != .bookDefault { parts.append("prompt: \(promptVariant.rawValue)") }
        return parts.joined(separator: " + ")
    }
}

extension Tiebreak: Codable {}

/// One problem's outcome on both arms, with the full response texts kept for
/// the drill-down screen (EvalRow itself stays slim for reports).
public struct ComparisonRow: Codable, Sendable, Equatable, Identifiable {
    public var uniqueID: String
    public var baseline: EvalRow
    public var enhanced: EvalRow
    /// Full baseline response text.
    public var baselineText: String
    /// The enhanced arm's selected/refined full text (representative sample
    /// for self-consistency).
    public var enhancedText: String
    /// Short trace of what the pipeline did ("vote 3–2 for 14/3", "revision
    /// accepted"), shown in the detail screen.
    public var enhancedTrace: [String]
    /// Model calls this problem cost across both arms. Optional so runs
    /// recorded before this field existed still decode.
    public var modelCalls: Int?

    public var id: String { uniqueID }

    public init(
        uniqueID: String,
        baseline: EvalRow,
        enhanced: EvalRow,
        baselineText: String,
        enhancedText: String,
        enhancedTrace: [String],
        modelCalls: Int? = nil
    ) {
        self.uniqueID = uniqueID
        self.baseline = baseline
        self.enhanced = enhanced
        self.baselineText = baselineText
        self.enhancedText = enhancedText
        self.enhancedTrace = enhancedTrace
        self.modelCalls = modelCalls
    }
}

/// Whole-run system metrics. Token counts don't exist on this API, so
/// throughput is characters/second (docs/divergences.md D-003); battery needs the
/// app-side probe (UIDevice) and stays nil on the Mac/simulator.
public struct RunMetrics: Codable, Sendable, Equatable {
    public var wallTime: TimeInterval
    public var totalResponseCharacters: Int
    public var charactersPerSecond: Double
    public var modelCalls: Int
    public var batteryStart: Double?
    public var batteryEnd: Double?
    /// Worst observed thermal state over the run ("nominal"/"fair"/"serious"/"critical").
    public var peakThermalState: String

    public init(
        wallTime: TimeInterval,
        totalResponseCharacters: Int,
        charactersPerSecond: Double,
        modelCalls: Int,
        batteryStart: Double?,
        batteryEnd: Double?,
        peakThermalState: String
    ) {
        self.wallTime = wallTime
        self.totalResponseCharacters = totalResponseCharacters
        self.charactersPerSecond = charactersPerSecond
        self.modelCalls = modelCalls
        self.batteryStart = batteryStart
        self.batteryEnd = batteryEnd
        self.peakThermalState = peakThermalState
    }

    /// Battery percentage points consumed, when the platform reports levels.
    public var batteryDrop: Double? {
        guard let s = batteryStart, let e = batteryEnd, s >= 0, e >= 0 else { return nil }
        return max(0, (s - e) * 100)
    }
}

/// A finished (or interrupted) baseline-vs-enhanced run.
public struct ComparisonRun: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var dataset: String
    public var config: TechniqueConfig
    public var startedAt: Date
    public var finishedAt: Date
    /// Rows completed so far — equal to the dataset size iff the run finished.
    public var rows: [ComparisonRow]
    /// Total problems in the dataset the run targeted.
    public var totalProblems: Int
    public var interrupted: Bool
    public var metrics: RunMetrics
    /// Failures a retry recovered from, so they never reached a row. Kept
    /// because they are otherwise invisible: the run's scores look untouched
    /// while the device is quietly failing more and more often. Optional so
    /// runs recorded before this field existed still decode.
    public var recoveredFailures: [RunFailure]
    /// Recovered failures dropped past `FailureLog.retainedRecoveredLimit`.
    /// Reported rather than silently truncating the count.
    public var droppedRecoveredFailures: Int
    /// How many times the run paused between problems to wait out a burst of
    /// failures. Part of the record because it is time the run spent doing
    /// nothing, and because a run that paused a lot met a struggling device
    /// even if it ended up with a clean score.
    public var outageCooldowns: Int

    public init(
        id: UUID,
        dataset: String,
        config: TechniqueConfig,
        startedAt: Date,
        finishedAt: Date,
        rows: [ComparisonRow],
        totalProblems: Int,
        interrupted: Bool,
        metrics: RunMetrics,
        recoveredFailures: [RunFailure] = [],
        droppedRecoveredFailures: Int = 0,
        outageCooldowns: Int = 0
    ) {
        self.id = id
        self.dataset = dataset
        self.config = config
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.rows = rows
        self.totalProblems = totalProblems
        self.interrupted = interrupted
        self.metrics = metrics
        self.recoveredFailures = recoveredFailures
        self.droppedRecoveredFailures = droppedRecoveredFailures
        self.outageCooldowns = outageCooldowns
    }

    /// Hand-written so that runs saved before the failure-telemetry fields
    /// existed still decode. `ComparisonStore.loadAll` drops anything that
    /// throws, so a synthesized initializer — which requires every
    /// non-optional key to be present — would silently delete the user's
    /// existing runs from the shelf rather than fail loudly.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        dataset = try c.decode(String.self, forKey: .dataset)
        config = try c.decode(TechniqueConfig.self, forKey: .config)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        finishedAt = try c.decode(Date.self, forKey: .finishedAt)
        rows = try c.decode([ComparisonRow].self, forKey: .rows)
        totalProblems = try c.decode(Int.self, forKey: .totalProblems)
        interrupted = try c.decode(Bool.self, forKey: .interrupted)
        metrics = try c.decode(RunMetrics.self, forKey: .metrics)
        recoveredFailures = try c.decodeIfPresent(
            [RunFailure].self, forKey: .recoveredFailures) ?? []
        droppedRecoveredFailures = try c.decodeIfPresent(
            Int.self, forKey: .droppedRecoveredFailures) ?? 0
        outageCooldowns = try c.decodeIfPresent(Int.self, forKey: .outageCooldowns) ?? 0
    }

    public var baselineCorrect: Int { rows.lazy.filter { $0.baseline.verdict == .correct }.count }
    public var enhancedCorrect: Int { rows.lazy.filter { $0.enhanced.verdict == .correct }.count }
    public var baselineAccuracy: Double { rows.isEmpty ? 0 : Double(baselineCorrect) / Double(rows.count) }
    public var enhancedAccuracy: Double { rows.isEmpty ? 0 : Double(enhancedCorrect) / Double(rows.count) }
}

/// Progress events for the run screen.
public enum ComparisonEvent: Sendable {
    case started(total: Int)
    /// A finished problem, plus running-correct counts for both arms.
    case row(index: Int, row: ComparisonRow, baselineCorrect: Int, enhancedCorrect: Int)
    case finished(ComparisonRun)
}

/// Platform hook for battery/thermal sampling. ReasoningKit ships a
/// ProcessInfo-based default; the app layers UIDevice battery on top.
public protocol MetricsProbe: Sendable {
    func batteryLevel() async -> Double?
    func thermalState() async -> String
}

public struct SystemMetricsProbe: MetricsProbe {
    public init() {}
    public func batteryLevel() async -> Double? { nil }
    public func thermalState() async -> String { Self.thermalStateNow() }

    /// Synchronous reader, so callers tracking a running peak don't need an
    /// await per sample. One mapping for every thermal readout in the project
    /// — collapsing `.serious`/`.critical` into something milder would make a
    /// hot run look comfortable.
    public static func thermalStateNow() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

/// Cooperative stop switch. Prefer this over cancelling the consuming task:
/// stopping lets the stream still deliver its `finished` event (with
/// `interrupted: true`), so a partial run is persisted rather than lost.
public actor RunStopper {
    public private(set) var isStopped = false
    public init() {}
    public func stop() { isStopped = true }
}

/// Runs the two arms sequentially per problem (the phone is not a GPU farm —
/// plan §6.4) and streams progress. Interruption-safe: a `RunStopper.stop()`
/// (or cancelling the consuming task) ends the run after the in-flight
/// problem; with the stopper, the partial run still arrives via `finished`.
public struct ComparisonEngine: Sendable {
    let generator: any TextGenerator
    let probe: any MetricsProbe
    /// Shared with the backend, so failures the backend retried away are
    /// attributed to the problem and arm that met them. Nil disables failure
    /// telemetry entirely; rows still record their own terminal failure.
    let telemetry: FailureLog?

    public init(
        generator: any TextGenerator = AppleFMBackend(),
        probe: any MetricsProbe = SystemMetricsProbe(),
        telemetry: FailureLog? = nil
    ) {
        self.generator = generator
        self.probe = probe
        self.telemetry = telemetry
    }

    public func run(
        problems: [MathProblem],
        dataset: String,
        config: TechniqueConfig,
        stopper: RunStopper? = nil
    ) -> AsyncThrowingStream<ComparisonEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let run = try await runAll(
                        problems: problems, dataset: dataset, config: config,
                        stopper: stopper, continuation: continuation)
                    continuation.yield(.finished(run))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func runAll(
        problems: [MathProblem],
        dataset: String,
        config: TechniqueConfig,
        stopper: RunStopper?,
        continuation: AsyncThrowingStream<ComparisonEvent, Error>.Continuation
    ) async throws -> ComparisonRun {
        let startedAt = Date()
        let clockStart = ContinuousClock.now
        let batteryStart = await probe.batteryLevel()
        var peakThermal = await probe.thermalState()
        var rows: [ComparisonRow] = []
        var baselineCorrect = 0
        var enhancedCorrect = 0
        var totalChars = 0
        var modelCalls = 0
        var interrupted = false
        var cooldownsApplied = 0

        continuation.yield(.started(total: problems.count))

        for (index, problem) in problems.enumerated() {
            let stopRequested = await stopper?.isStopped ?? false
            if Task.isCancelled || stopRequested {
                interrupted = true
                break
            }

            // Pace the run through an outage rather than sprinting through it.
            // The failures that spoil a batch this way are instantaneous, so
            // without this the run burns through problems as fast as it can
            // read them — losing every one to a fault that clears on its own a
            // few tens of seconds later. Cancellation-aware, so a stop request
            // is not made to sit out the wait.
            if let cooldown = await telemetry?.outageCooldown() {
                cooldownsApplied += 1
                do {
                    try await Task.sleep(for: cooldown)
                } catch {
                    interrupted = true
                    break
                }
            }

            let baselineOutcome = await runBaselineArm(problem: problem, config: config)
            let enhancedOutcome = await runEnhancedArm(problem: problem, config: config)
            modelCalls += baselineOutcome.calls + enhancedOutcome.calls
            totalChars += baselineOutcome.row.responseLength + enhancedOutcome.row.responseLength

            let row = ComparisonRow(
                uniqueID: problem.uniqueID,
                baseline: baselineOutcome.row,
                enhanced: enhancedOutcome.row,
                baselineText: baselineOutcome.text,
                enhancedText: enhancedOutcome.text,
                enhancedTrace: enhancedOutcome.trace,
                modelCalls: baselineOutcome.calls + enhancedOutcome.calls)
            rows.append(row)
            if row.baseline.verdict == .correct { baselineCorrect += 1 }
            if row.enhanced.verdict == .correct { enhancedCorrect += 1 }

            let thermal = await probe.thermalState()
            peakThermal = Self.worseThermal(peakThermal, thermal)

            continuation.yield(.row(
                index: index, row: row,
                baselineCorrect: baselineCorrect, enhancedCorrect: enhancedCorrect))
        }

        let wallTime = Self.seconds(since: clockStart)
        let metrics = RunMetrics(
            wallTime: wallTime,
            totalResponseCharacters: totalChars,
            charactersPerSecond: wallTime > 0 ? Double(totalChars) / wallTime : 0,
            modelCalls: modelCalls,
            batteryStart: batteryStart,
            batteryEnd: await probe.batteryLevel(),
            peakThermalState: peakThermal)

        return ComparisonRun(
            id: UUID(),
            dataset: dataset,
            config: config,
            startedAt: startedAt,
            finishedAt: Date(),
            rows: rows,
            totalProblems: problems.count,
            interrupted: interrupted,
            metrics: metrics,
            recoveredFailures: await telemetry?.recovered() ?? [],
            droppedRecoveredFailures: await telemetry?.droppedRecoveredCount() ?? 0,
            outageCooldowns: cooldownsApplied)
    }

    // MARK: - Arms

    private struct ArmOutcome {
        var row: EvalRow
        var text: String
        var trace: [String]
        var calls: Int
    }

    /// The out-of-the-box arm: the book's plain template, greedy, one call.
    private func runBaselineArm(problem: MathProblem, config: TechniqueConfig) async -> ArmOutcome {
        let prompt = PromptTemplates.math(question: problem.problem, variant: config.promptVariant)
        let start = ContinuousClock.now
        await telemetry?.begin(uniqueID: problem.uniqueID, arm: .baseline)
        do {
            let result = try await generator.generate(GenerationRequest(
                prompt: prompt, sampling: .greedy, maxNewTokens: config.maxNewTokens))
            return await grade(
                problem: problem, text: result.text, result: result,
                latencyFallback: start, trace: ["plain template, greedy"], calls: 1, arm: .baseline)
        } catch {
            return await errorOutcome(
                problem: problem, error: error, since: start, calls: 1, arm: .baseline)
        }
    }

    /// The enhanced arm: CoT prompt → candidates → selection → refinement,
    /// per the enabled techniques.
    private func runEnhancedArm(problem: MathProblem, config: TechniqueConfig) async -> ArmOutcome {
        let start = ContinuousClock.now
        var trace: [String] = []
        var calls = 0
        await telemetry?.begin(uniqueID: problem.uniqueID, arm: .enhanced)

        var prompt = PromptTemplates.math(question: problem.problem, variant: config.promptVariant)
        if config.cotEnabled {
            // The book separates the instruction from the prompt with a blank
            // line (p. 100); the config stores only the editable wording.
            prompt += "\n\n" + config.cotPrompt
            trace.append("chain-of-thought suffix appended")
        }

        do {
            var selectedText: String
            var shortAnswer: String?

            if config.selfConsistencyEnabled {
                let runner = SelfConsistencyRunner(config: SelfConsistencyConfig(
                    k: config.sampleCount,
                    temperature: config.temperature,
                    topP: config.topP,
                    baseSeed: config.baseSeed,
                    tiebreak: config.tiebreak,
                    earlyStopOnMajority: config.earlyStopOnMajority,
                    maxNewTokens: config.maxNewTokens))
                let vote = try await runner.run(
                    question: prompt,
                    generator: generator,
                    tiebreakScorer: config.bestOfNEnabled ? HeuristicScorer() : nil)
                calls += vote.generationsRequested
                trace.append("self-consistency: \(vote.generationsRequested) samples, counts \(Self.describe(counts: vote.counts))")

                if let winner = vote.winner {
                    shortAnswer = winner
                    selectedText = vote.samples.first(where: { $0.voteKey == winner })?.text
                        ?? vote.samples.first?.text ?? ""
                    trace.append("vote winner: \(winner)")
                } else {
                    // Unbroken tie: fall back to the heuristic scorer over the
                    // sampled candidates (Exercise 5.1's spirit).
                    let candidates = vote.samples.map(\.text)
                    let pick = try await BestOfN.select(
                        candidates: candidates, question: problem.problem, scorer: HeuristicScorer())
                    selectedText = candidates[pick.index]
                    trace.append("tie unresolved by vote; heuristic pick of sample #\(pick.index + 1)")
                }
            } else if config.bestOfNEnabled {
                var candidates: [String] = []
                for i in 0..<config.bestOfN {
                    try Task.checkCancellation()
                    let result = try await generator.generate(GenerationRequest(
                        prompt: prompt,
                        sampling: .sampled(
                            temperature: config.temperature, topP: config.topP,
                            seed: config.baseSeed + UInt64(i) + 1),
                        maxNewTokens: config.maxNewTokens))
                    candidates.append(result.text)
                    calls += 1
                }
                let pick = try await BestOfN.select(
                    candidates: candidates, question: problem.problem, scorer: HeuristicScorer())
                selectedText = candidates[pick.index]
                trace.append("best-of-\(config.bestOfN): heuristic picked sample #\(pick.index + 1) (score \(String(format: "%.3f", pick.score)))")
            } else {
                let result = try await generator.generate(GenerationRequest(
                    prompt: prompt, sampling: .greedy, maxNewTokens: config.maxNewTokens))
                calls += 1
                selectedText = result.text
                trace.append(config.cotEnabled ? "single greedy generation (CoT)" : "single greedy generation")
            }

            if config.refinementEnabled {
                let refined = await refine(
                    question: problem.problem, draft: selectedText,
                    iterations: config.refinementIterations, maxNewTokens: config.maxNewTokens)
                calls += refined.calls
                trace.append(contentsOf: refined.trace)
                selectedText = refined.text
                shortAnswer = nil // regrade from the refined text
            }

            let answer = try shortAnswer ?? AnswerExtraction.extractFinalCandidate(selectedText)
            let verdict: Verdict = (try Grader.gradeAnswer(modelAnswer: answer, groundTruth: problem.answer))
                ? .correct : .incorrect
            let latency = Self.seconds(since: start)
            return ArmOutcome(
                row: EvalRow(
                    uniqueID: problem.uniqueID,
                    verdict: verdict,
                    extractedAnswer: answer,
                    tokenCount: nil,
                    latency: latency,
                    responseLength: selectedText.count),
                text: selectedText,
                trace: trace,
                calls: calls)
        } catch {
            var outcome = await errorOutcome(
                problem: problem, error: error, since: start, calls: calls + 1, arm: .enhanced)
            outcome.trace = trace + outcome.trace
            return outcome
        }
    }

    /// Critique→refine rounds over an existing draft (accept on `>=`, the
    /// book's Listing 5.12 rule). Separate from `SelfRefinementRunner` only
    /// because here the draft comes from the earlier pipeline stages.
    private func refine(
        question: String, draft: String, iterations: Int, maxNewTokens: Int
    ) async -> (text: String, trace: [String], calls: Int) {
        let scorer = HeuristicScorer()
        var current = draft
        var trace: [String] = []
        var calls = 0
        do {
            var currentScore = try await scorer.score(question: question, answer: current)
            for round in 1...max(1, iterations) {
                try Task.checkCancellation()
                let critique = try await generator.generate(GenerationRequest(
                    prompt: PromptTemplates.critique(question: question, draft: current),
                    sampling: .greedy, maxNewTokens: maxNewTokens)).text
                let revision = try await generator.generate(GenerationRequest(
                    prompt: PromptTemplates.refine(question: question, draft: current, critique: critique),
                    sampling: .greedy, maxNewTokens: maxNewTokens)).text
                calls += 2
                let revisionScore = try await scorer.score(question: question, answer: revision)
                if revisionScore >= currentScore {
                    current = revision
                    currentScore = revisionScore
                    trace.append("refinement round \(round): revision accepted (score \(String(format: "%.3f", revisionScore)))")
                } else {
                    trace.append("refinement round \(round): revision rejected (\(String(format: "%.3f", revisionScore)) < \(String(format: "%.3f", currentScore)))")
                }
            }
        } catch is CancellationError {
            trace.append("refinement stopped early")
        } catch {
            trace.append("refinement aborted: \(error.localizedDescription)")
        }
        return (current, trace, calls)
    }

    // MARK: - Grading + plumbing

    private func grade(
        problem: MathProblem, text: String, result: GenerationResult,
        latencyFallback: ContinuousClock.Instant, trace: [String], calls: Int, arm: EvalArm
    ) async -> ArmOutcome {
        do {
            let answer = try AnswerExtraction.extractFinalCandidate(text)
            let verdict: Verdict = (try Grader.gradeAnswer(modelAnswer: answer, groundTruth: problem.answer))
                ? .correct : .incorrect
            return ArmOutcome(
                row: EvalRow(
                    uniqueID: problem.uniqueID,
                    verdict: verdict,
                    extractedAnswer: answer,
                    tokenCount: result.tokenCount,
                    latency: result.wallTime,
                    responseLength: text.count,
                    truncated: result.finishReason == .maxTokens),
                text: text,
                trace: trace,
                calls: calls)
        } catch {
            return await errorOutcome(
                problem: problem, error: error, since: latencyFallback, calls: calls, arm: arm)
        }
    }

    private func errorOutcome(
        problem: MathProblem, error: Error, since start: ContinuousClock.Instant,
        calls: Int, arm: EvalArm
    ) async -> ArmOutcome {
        let failure = await resolveFailure(error, arm: arm, uniqueID: problem.uniqueID)
        let rendered = Self.describe(failure)
        return ArmOutcome(
            row: EvalRow(
                uniqueID: problem.uniqueID,
                verdict: rendered.verdict,
                extractedAnswer: "",
                tokenCount: nil,
                latency: Self.seconds(since: start),
                responseLength: 0,
                failure: failure),
            text: rendered.text,
            trace: [rendered.note],
            calls: calls)
    }

    /// The failure record to attach to a row.
    ///
    /// The backend's own record wins when there is one, because only the
    /// backend knows how many attempts it made before giving up. Errors that
    /// never reached the backend — the verifier throwing, a cancellation — are
    /// captured here instead.
    private func resolveFailure(
        _ error: Error, arm: EvalArm, uniqueID: String
    ) async -> RunFailure {
        let recorded = await telemetry?.drainPending() ?? []
        if var terminal = recorded.last(where: { !$0.recovered }) {
            terminal.arm = arm
            terminal.uniqueID = uniqueID
            return terminal
        }
        return RunFailure.capture(error, arm: arm, uniqueID: uniqueID)
    }

    /// The verdict stays coarse — `.refused` or `.error`, the two categories
    /// persisted reports already decode — while the row text and trace carry
    /// the distinction that matters when reading a spoiled batch. A rate limit
    /// that outlasted the backend's retries, a context overflow, and a safety
    /// check that failed to run are all the system's or the harness's problem
    /// rather than the model's, and none of them may read as one more
    /// anonymous failure.
    private static func describe(_ failure: RunFailure) -> (verdict: Verdict, text: String, note: String) {
        let attempts = failure.attempts > 1 ? " after \(failure.attempts) attempts" : ""
        switch failure.category {
        case .refused:
            return (.refused, "(the model declined to answer)", "model refused")
        case .rateLimited:
            // The reset hint is the only clue about how long the throttle
            // lasted, so it stays in the trace where a spoiled batch is read.
            let hint = failure.metadata["resetDate"].map { " — limit resets \($0)" } ?? ""
            return (.error,
                    "(rate limited: the system model throttled this run\(hint))",
                    "error: rate limited, retries exhausted\(attempts)\(hint)")
        case .contextOverflow:
            return (.error,
                    "(context overflow: \(failure.message))",
                    "error: context window exceeded — \(failure.message)")
        case .guardrailUnavailable:
            // Named precisely on purpose: this is the on-device safety check
            // breaking, not the content being judged unsafe, and reading it as
            // a refusal would turn an infrastructure fault into a claim about
            // the question.
            return (.error,
                    "(the on-device safety check failed to run — \(failure.causeSignature); the question was never judged unsafe)",
                    "error: safety check unavailable (\(failure.causeSignature))\(attempts)")
        case .timeout:
            return (.error,
                    "(timed out waiting for the model)",
                    "error: model timed out\(attempts)")
        case .grading:
            return (.error,
                    "(the verifier failed on this response: \(failure.message))",
                    "error: grading failed — \(failure.message)")
        case .cancelled:
            return (.error, "(the run was stopped before this finished)", "error: cancelled")
        case .unsupported, .backendUnavailable, .unknown:
            return (.error, "(error: \(failure.message))",
                    "error: \(failure.message) [\(failure.signature)]")
        }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> TimeInterval {
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    private static func describe(counts: [String: Int]) -> String {
        counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .map { "\($0.key)×\($0.value)" }
            .joined(separator: ", ")
    }

    static func worseThermal(_ a: String, _ b: String) -> String {
        let order = ["nominal": 0, "fair": 1, "serious": 2, "critical": 3, "unknown": 0]
        return (order[b] ?? 0) > (order[a] ?? 0) ? b : a
    }
}

/// Persistence for finished comparison runs (Application Support/ReasoningKit/
/// Comparisons/<uuid>.json). Append-only, like everything else here.
public enum ComparisonStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ReasoningKit/Comparisons", isDirectory: true)
    }

    @discardableResult
    public static func save(_ run: ComparisonRun) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        // Dates encode as Double timeIntervalSinceReferenceDate (the default
        // strategy): unlike .iso8601 it preserves sub-second precision, so a
        // saved run round-trips losslessly (startedAt/finishedAt come from
        // Date() and carry microseconds).
        encoder.outputFormatting = [.sortedKeys]
        let url = directory.appendingPathComponent("\(run.id.uuidString).json")
        try encoder.encode(run).write(to: url, options: .atomic)
        return url
    }

    /// All saved runs, newest first.
    public static func loadAll() -> [ComparisonRun] {
        let decoder = JSONDecoder()
        // Matches the encoder: default (deferredToDate) strategy, lossless.
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(ComparisonRun.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    public static func delete(_ run: ComparisonRun) {
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent("\(run.id.uuidString).json"))
    }
}

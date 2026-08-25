import Foundation
import Observation
import ReasoningKit
import SwiftUI

/// Which problem set a run covers.
enum DatasetChoice: String, CaseIterable, Codable, Identifiable {
    /// 25 problems, 5 per difficulty level — a ~coffee-break run.
    case dev25
    /// The book's full 500-problem MATH-500 test set — hours, plug in.
    case math500

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dev25: return "Dev 25"
        case .math500: return "Full MATH-500"
        }
    }

    var subtitle: String {
        switch self {
        case .dev25: return "25 problems, 5 per level — quick sanity run"
        case .math500: return "All 500 problems — hours; keep the phone plugged in"
        }
    }

    func load() throws -> [MathProblem] {
        switch self {
        case .dev25: return try MathDataset.dev25()
        case .math500: return try MathDataset.math500()
        }
    }
}

/// Where a single problem stands in the in-flight run.
enum ProblemStatus: Equatable {
    case pending
    case inProgress
    case done(ComparisonRow)

    var label: String {
        switch self {
        case .pending: return "Pending"
        case .inProgress: return "Running"
        case .done: return "Complete"
        }
    }
}

/// Live progress for the run screen.
struct RunProgress {
    var total: Int = 0
    var completed: Int = 0
    var baselineCorrect: Int = 0
    var enhancedCorrect: Int = 0
    var startedAt: Date = .now

    var fraction: Double { total > 0 ? Double(completed) / Double(total) : 0 }

    /// Rough ETA from the running average pace.
    var etaSeconds: TimeInterval? {
        guard completed > 0, total > completed else { return nil }
        let perProblem = Date.now.timeIntervalSince(startedAt) / Double(completed)
        return perProblem * Double(total - completed)
    }
}

/// One shared state object for the whole app: the experiment configuration
/// (persisted), the run lifecycle around `ComparisonEngine`, and the shelf of
/// saved runs.
@Observable
@MainActor
final class AppModel {
    // MARK: - Configuration (persisted)

    var config: TechniqueConfig {
        didSet { persistConfig() }
    }
    var dataset: DatasetChoice {
        didSet { UserDefaults.standard.set(dataset.rawValue, forKey: Self.datasetKey) }
    }

    // MARK: - Model availability

    let availability = ModelAvailability.current()

    // MARK: - Run lifecycle

    enum RunState {
        case idle
        case running(RunProgress)
        case failed(String)
    }

    private(set) var runState: RunState = .idle
    /// Whether the full-screen run view is showing. The run itself is
    /// independent of this — hiding the screen keeps the run going.
    var showRunSheet = false
    /// Set when a run finishes so the home screen can push straight into the
    /// results; cleared once consumed.
    var lastFinishedRunID: UUID?
    /// A graceful stop has been requested and we're waiting for the problem
    /// in flight. With self-consistency that can be a minute or more, so the
    /// UI says so rather than looking frozen.
    private(set) var isStopping = false
    private var runTask: Task<Void, Never>?
    private var stopper: RunStopper?

    /// Every problem in the run's dataset, in order — the live worksheet
    /// renders this, so a resumed run still shows the problems it inherited.
    private(set) var runProblems: [MathProblem] = []
    /// The problems this leg actually executes. Equal to `runProblems` for a
    /// fresh run; only the unfinished remainder when resuming, which is why
    /// engine row indices are looked up here and not in `runProblems`.
    private var runQueue: [MathProblem] = []
    /// Finished rows so far, keyed by problem id, for O(1) status lookup.
    private(set) var completedRows: [String: ComparisonRow] = [:]
    /// The problem being worked right now (nil once the run ends).
    private(set) var inProgressID: String?
    /// Filter state for the run worksheet. Lives here rather than in the view
    /// because the full-screen cover is destroyed and rebuilt by Hide.
    var worksheetOnlyDifferences = false
    /// Navigation inside the run screen. Held here because the full-screen
    /// cover is torn down by Hide, which would otherwise pop an open problem.
    var runNavPath = NavigationPath()

    // Enough state to persist a partial run if the graceful stop is forced.
    private var accumulatedRows: [ComparisonRow] = []
    private var runStartedAt = Date.now
    private var runDataset = ""
    private var runConfig = TechniqueConfig()
    private var runBatteryStart: Double?
    /// Shared by the backend and the engine for this run, so failures the
    /// backend retried away are still attributed to the problem that met them.
    private var runTelemetry: FailureLog?
    /// Recovered failures inherited from earlier legs of a resumed run, plus
    /// this leg's, mirrored on the main actor so `buildRun` stays synchronous.
    private var priorRecoveredFailures: [RunFailure] = []
    private var legRecoveredFailures: [RunFailure] = []
    private var droppedRecoveredFailures = 0
    /// Totals inherited from earlier legs of a resumed run, so the merged
    /// record reports the whole experiment rather than just this sitting.
    private var priorWallTime: TimeInterval = 0
    /// When the current leg began, so elapsed time adds to `priorWallTime`
    /// instead of restarting the clock on a resumed run.
    private var legStartedAt = Date.now
    /// Assigned once per run so every checkpoint overwrites the same record
    /// instead of littering the store with partial duplicates.
    private var runID = UUID()
    private var runPeakThermal = "nominal"
    /// The most recently cancelled engine task. A new run waits for it so two
    /// pipelines can never issue model requests at once.
    private var retiringRunTask: Task<Void, Never>?
    /// Rows already written to disk, so checkpoints are cheap and rare.
    private var checkpointedRowCount = 0
    private static let checkpointEvery = 5

    var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    // MARK: - Saved runs

    private(set) var savedRuns: [ComparisonRun] = []

    #if DEBUG
    /// Set by the `REASONINGLAB_AUTOSTART=demo` hook: run against a scripted
    /// stand-in instead of the real model, so the live worksheet can be
    /// smoke-tested where Foundation Models isn't reachable (the simulator).
    var useDemoGenerator = false
    #endif

    private static let configKey = "reasoninglab.techniqueConfig.v1"
    private static let datasetKey = "reasoninglab.dataset.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.configKey),
           var saved = try? JSONDecoder().decode(TechniqueConfig.self, from: data) {
            // Migration: cotPrompt used to be stored suffix-style with a
            // leading blank line; it is now the bare instruction.
            saved.cotPrompt = saved.cotPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if saved.cotPrompt.isEmpty { saved.cotPrompt = TechniqueConfig().cotPrompt }
            config = saved
        } else {
            config = TechniqueConfig()
        }
        dataset = UserDefaults.standard.string(forKey: Self.datasetKey)
            .flatMap(DatasetChoice.init(rawValue:)) ?? .dev25
        refreshSavedRuns()
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configKey)
        }
    }

    func resetConfigToBookDefaults() {
        config = TechniqueConfig()
    }

    func refreshSavedRuns() {
        savedRuns = ComparisonStore.loadAll()
    }

    /// Status of one problem in the in-flight run.
    func status(for problem: MathProblem) -> ProblemStatus {
        if let row = completedRows[problem.uniqueID] { return .done(row) }
        if problem.uniqueID == inProgressID { return .inProgress }
        return .pending
    }

    /// Size of the dataset the in-flight run targeted, when it's still known.
    private var totalProblemsForCurrentRun: Int? {
        if case .running(let progress) = runState, progress.total > 0 { return progress.total }
        return nil
    }

    // MARK: - Driving a run

    func startRun() {
        guard !isRunning else { return }
        let problems: [MathProblem]
        do {
            problems = try dataset.load()
        } catch {
            runState = .failed("Could not load the dataset: \(error.localizedDescription)")
            return
        }
        launch(
            allProblems: problems,
            queue: problems,
            priorRows: [],
            runID: UUID(),
            dataset: dataset.rawValue,
            config: config,
            startedAt: .now,
            priorWallTime: 0,
            batteryStart: nil,
            priorRecovered: [],
            priorDroppedRecovered: 0)
    }

    /// Whether a saved run can be picked up where it left off.
    func isResumable(_ run: ComparisonRun) -> Bool {
        run.interrupted
            && run.rows.count < run.totalProblems
            && DatasetChoice(rawValue: run.dataset) != nil
    }

    /// Continues an interrupted run: the problems it already graded are kept,
    /// only the remainder is generated, and the result merges back into the
    /// same record. The ORIGINAL configuration is reused — resuming with
    /// today's settings would silently produce a run whose rows came from two
    /// different experiments.
    func resume(_ run: ComparisonRun) {
        guard !isRunning, isResumable(run) else { return }
        let all: [MathProblem]
        do {
            guard let choice = DatasetChoice(rawValue: run.dataset) else {
                runState = .failed("This run used a dataset this build doesn't have.")
                return
            }
            all = try choice.load()
        } catch {
            runState = .failed("Could not load the dataset: \(error.localizedDescription)")
            return
        }

        let done = Set(run.rows.map(\.uniqueID))
        let remaining = all.filter { !done.contains($0.uniqueID) }
        guard !remaining.isEmpty else {
            lastFinishedRunID = run.id
            return
        }
        launch(
            allProblems: all,
            queue: remaining,
            priorRows: run.rows,
            runID: run.id,
            dataset: run.dataset,
            config: run.config,
            startedAt: run.startedAt,
            priorWallTime: run.metrics.wallTime,
            batteryStart: run.metrics.batteryStart,
            priorRecovered: run.recoveredFailures,
            priorDroppedRecovered: run.droppedRecoveredFailures)
    }

    /// The one path that starts an engine, shared by fresh and resumed runs.
    private func launch(
        allProblems: [MathProblem],
        queue: [MathProblem],
        priorRows: [ComparisonRow],
        runID: UUID,
        dataset datasetName: String,
        config runConfiguration: TechniqueConfig,
        startedAt: Date,
        priorWallTime: TimeInterval,
        batteryStart: Double?,
        priorRecovered: [RunFailure],
        priorDroppedRecovered: Int
    ) {
        let probe = DeviceMetricsProbe()
        // One log per run, shared by the backend and the engine: the backend
        // records what it retried, the engine says which problem and arm was
        // in flight when it happened.
        let telemetry = FailureLog()
        runTelemetry = telemetry
        var generator: any TextGenerator = AppleFMBackend(telemetry: telemetry)
        #if DEBUG
        if useDemoGenerator {
            generator = DemoGenerator(
                answersByProblem: Dictionary(
                    allProblems.map { ($0.problem, $0.answer) },
                    uniquingKeysWith: { first, _ in first }))
        }
        #endif
        let engine = ComparisonEngine(generator: generator, probe: probe, telemetry: telemetry)
        let stopper = RunStopper()
        self.stopper = stopper

        var progress = RunProgress(
            total: allProblems.count,
            completed: priorRows.count,
            baselineCorrect: priorRows.filter { $0.baseline.verdict == .correct }.count,
            enhancedCorrect: priorRows.filter { $0.enhanced.verdict == .correct }.count,
            startedAt: .now)
        runState = .running(progress)
        showRunSheet = true
        isStopping = false
        accumulatedRows = priorRows
        runProblems = allProblems
        runQueue = queue
        completedRows = Dictionary(priorRows.map { ($0.uniqueID, $0) }, uniquingKeysWith: { first, _ in first })
        inProgressID = queue.first?.uniqueID
        worksheetOnlyDifferences = false
        runNavPath = NavigationPath()
        self.runID = runID
        runPeakThermal = SystemMetricsProbe.thermalStateNow()
        checkpointedRowCount = priorRows.count
        runStartedAt = startedAt
        self.priorWallTime = priorWallTime
        legStartedAt = .now
        runDataset = datasetName
        runConfig = runConfiguration
        runBatteryStart = batteryStart
        priorRecoveredFailures = priorRecovered
        legRecoveredFailures = []
        droppedRecoveredFailures = priorDroppedRecovered
        if batteryStart == nil {
            Task { [weak self] in self?.runBatteryStart = await probe.batteryLevel() }
        }
        UIApplication.shared.isIdleTimerDisabled = true

        let retiring = retiringRunTask
        runTask = Task { [weak self] in
            // Never overlap a previous engine that may still be unwinding.
            await retiring?.value
            defer {
                Task { @MainActor in
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
            do {
                for try await event in engine.run(
                    problems: queue, dataset: datasetName, config: runConfiguration, stopper: stopper
                ) {
                    guard let self else { return }
                    switch event {
                    case .started:
                        // `total` counts this leg; the worksheet counts the
                        // whole dataset, so the launcher's value stands.
                        self.runState = .running(progress)
                    case .row(let index, let row, _, _):
                        self.accumulatedRows.append(row)
                        self.completedRows[row.uniqueID] = row
                        // Indices address the queue, not the full dataset.
                        let next = index + 1
                        self.inProgressID = next < self.runQueue.count
                            ? self.runQueue[next].uniqueID : nil
                        progress.completed += 1
                        if row.baseline.verdict == .correct { progress.baselineCorrect += 1 }
                        if row.enhanced.verdict == .correct { progress.enhancedCorrect += 1 }
                        self.runState = .running(progress)
                        self.runPeakThermal = Self.worseThermal(
                            self.runPeakThermal, SystemMetricsProbe.thermalStateNow())
                        // Mirror the log onto the main actor so `buildRun`
                        // — called from synchronous checkpoint paths — can
                        // include failures the backend retried away.
                        self.legRecoveredFailures = await telemetry.recovered()
                        self.droppedRecoveredFailures =
                            priorDroppedRecovered + (await telemetry.droppedRecoveredCount())
                        self.checkpointIfNeeded()
                    case .finished(let legRun):
                        // Build the record from our own accumulated state so a
                        // resumed run reports the whole experiment, not just
                        // this leg.
                        let merged = self.buildRun(interrupted: legRun.interrupted)
                        try? ComparisonStore.save(merged)
                        self.clearRunState()
                        self.refreshSavedRuns()
                        self.isStopping = false
                        self.runState = .idle
                        self.showRunSheet = false
                        self.lastFinishedRunID = merged.id
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    // Keep whatever was graded before the failure.
                    self.checkpoint(force: true)
                    self.isStopping = false
                    self.clearRunState()
                    self.runState = .failed(error.localizedDescription)
                    self.showRunSheet = false
                    self.refreshSavedRuns()
                }
            }
        }
    }

    /// Graceful stop: the engine checks the stop flag between problems, so
    /// the one in flight finishes first — with self-consistency that can take
    /// a minute or more. The partial run is then saved and opened like any
    /// completed run (marked interrupted).
    func stopRun() {
        guard isRunning, !isStopping else { return }
        isStopping = true
        let stopper = self.stopper
        Task { await stopper?.stop() }
    }

    /// Escape hatch: abandon the problem in flight immediately. Everything
    /// graded so far is still saved and opened, so the work isn't lost — only
    /// the partial problem is discarded.
    func forceStopRun() {
        guard isRunning else { return }
        // Hold the cancelled task: the engine may still be unwinding a request,
        // and a new run must not start issuing calls alongside it.
        runTask?.cancel()
        retiringRunTask = runTask
        runTask = nil
        stopper = nil
        isStopping = false
        UIApplication.shared.isIdleTimerDisabled = false

        let saved = checkpoint(force: true)
        clearRunState()
        runState = .idle
        showRunSheet = false
        if let saved {
            refreshSavedRuns()
            lastFinishedRunID = saved
        }
    }

    /// Persist the partial run every few problems so a suspended or killed app
    /// costs a handful of problems rather than hours of work. Checkpoints
    /// reuse the run's id, so each one replaces the last.
    private func checkpointIfNeeded() {
        guard accumulatedRows.count - checkpointedRowCount >= Self.checkpointEvery else { return }
        _ = checkpoint(force: false)
    }

    /// Writes the in-flight run as an interrupted record. Returns its id when
    /// something was written.
    @discardableResult
    func checkpoint(force: Bool) -> UUID? {
        guard isRunning, !accumulatedRows.isEmpty else { return nil }
        guard force || accumulatedRows.count > checkpointedRowCount else { return nil }
        let run = buildRun(interrupted: true)
        do {
            try ComparisonStore.save(run)
            checkpointedRowCount = accumulatedRows.count
            return run.id
        } catch {
            return nil
        }
    }

    /// Called when the app leaves the foreground: iOS suspends us, so the run
    /// stalls — bank the work before that happens.
    func handleLeavingForeground() {
        _ = checkpoint(force: true)
        refreshSavedRuns()
    }

    /// Builds the record for the run as a whole — every row it has graded
    /// across every leg, with this leg's elapsed time added to what earlier
    /// legs already spent.
    private func buildRun(interrupted: Bool) -> ComparisonRun {
        let rows = accumulatedRows
        let wallTime = priorWallTime + Date.now.timeIntervalSince(legStartedAt)
        let characters = rows.reduce(0) { $0 + $1.baseline.responseLength + $1.enhanced.responseLength }
        // Per-row call counts are exact; sum only what was recorded.
        let calls = rows.compactMap(\.modelCalls).reduce(0, +)
        let batteryNow = UIDevice.current.batteryLevel
        return ComparisonRun(
            id: runID,
            dataset: runDataset,
            config: runConfig,
            startedAt: runStartedAt,
            finishedAt: .now,
            rows: rows,
            totalProblems: runProblems.isEmpty ? rows.count : runProblems.count,
            interrupted: interrupted,
            metrics: RunMetrics(
                wallTime: wallTime,
                totalResponseCharacters: characters,
                charactersPerSecond: wallTime > 0 ? Double(characters) / wallTime : 0,
                modelCalls: calls,
                batteryStart: runBatteryStart,
                batteryEnd: batteryNow >= 0 ? Double(batteryNow) : nil,
                peakThermalState: runPeakThermal),
            recoveredFailures: priorRecoveredFailures + legRecoveredFailures,
            droppedRecoveredFailures: droppedRecoveredFailures)
    }

    /// Drops run-scoped state at every terminal path, so a later stray call
    /// can't resurrect finished rows as a second, "interrupted" run.
    private func clearRunState() {
        accumulatedRows = []
        runProblems = []
        runQueue = []
        completedRows = [:]
        inProgressID = nil
        checkpointedRowCount = 0
        priorWallTime = 0
        stopper = nil
        runTelemetry = nil
        priorRecoveredFailures = []
        legRecoveredFailures = []
        droppedRecoveredFailures = 0
    }

    /// Clears a terminal state (e.g. the failure alert) back to idle.
    func dismissRunResult() {
        if case .failed = runState { runState = .idle }
    }

    private static func worseThermal(_ a: String, _ b: String) -> String {
        let rank = ["nominal": 0, "fair": 1, "serious": 2, "critical": 3, "unknown": 0]
        return (rank[b] ?? 0) > (rank[a] ?? 0) ? b : a
    }

    func delete(_ run: ComparisonRun) {
        ComparisonStore.delete(run)
        refreshSavedRuns()
    }
}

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
    var latestRow: ComparisonRow?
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

    /// The problems the in-flight run is working through, in order — the
    /// live worksheet the run screen renders.
    private(set) var runProblems: [MathProblem] = []
    /// Finished rows so far, keyed by problem id, for O(1) status lookup.
    private(set) var completedRows: [String: ComparisonRow] = [:]
    /// The problem being worked right now (nil once the run ends).
    private(set) var inProgressID: String?

    // Enough state to persist a partial run if the graceful stop is forced.
    private var accumulatedRows: [ComparisonRow] = []
    private var runStartedAt = Date.now
    private var runDataset = ""
    private var runConfig = TechniqueConfig()
    private var runBatteryStart: Double?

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

        let probe = DeviceMetricsProbe()
        var generator: any TextGenerator = AppleFMBackend()
        #if DEBUG
        if useDemoGenerator {
            generator = DemoGenerator(
                answersByProblem: Dictionary(
                    problems.map { ($0.problem, $0.answer) },
                    uniquingKeysWith: { first, _ in first }))
        }
        #endif
        let engine = ComparisonEngine(generator: generator, probe: probe)
        let stopper = RunStopper()
        self.stopper = stopper
        var progress = RunProgress(total: problems.count, startedAt: .now)
        runState = .running(progress)
        showRunSheet = true
        isStopping = false
        accumulatedRows = []
        runProblems = problems
        completedRows = [:]
        inProgressID = problems.first?.uniqueID
        runStartedAt = .now
        runDataset = dataset.rawValue
        runConfig = config
        runBatteryStart = nil
        Task { [weak self] in self?.runBatteryStart = await probe.batteryLevel() }
        UIApplication.shared.isIdleTimerDisabled = true

        let config = self.config
        let datasetName = dataset.rawValue
        runTask = Task { [weak self] in
            defer {
                Task { @MainActor in
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
            do {
                for try await event in engine.run(
                    problems: problems, dataset: datasetName, config: config, stopper: stopper
                ) {
                    guard let self else { return }
                    switch event {
                    case .started(let total):
                        progress.total = total
                        self.runState = .running(progress)
                    case .row(let index, let row, let baseline, let enhanced):
                        self.accumulatedRows.append(row)
                        self.completedRows[row.uniqueID] = row
                        let next = index + 1
                        self.inProgressID = next < self.runProblems.count
                            ? self.runProblems[next].uniqueID : nil
                        progress.completed += 1
                        progress.baselineCorrect = baseline
                        progress.enhancedCorrect = enhanced
                        progress.latestRow = row
                        self.runState = .running(progress)
                    case .finished(let run):
                        try? ComparisonStore.save(run)
                        self.refreshSavedRuns()
                        self.isStopping = false
                        self.inProgressID = nil
                        self.runState = .idle
                        self.showRunSheet = false
                        self.lastFinishedRunID = run.id
                    }
                }
            } catch {
                await MainActor.run {
                    self?.isStopping = false
                    self?.runState = .failed(error.localizedDescription)
                    self?.showRunSheet = false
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
        let total = totalProblemsForCurrentRun
        runTask?.cancel()
        runTask = nil
        stopper = nil
        isStopping = false
        inProgressID = nil
        UIApplication.shared.isIdleTimerDisabled = false
        runState = .idle
        showRunSheet = false

        guard !accumulatedRows.isEmpty else { return }
        let rows = accumulatedRows
        let wallTime = Date.now.timeIntervalSince(runStartedAt)
        let characters = rows.reduce(0) { $0 + $1.baseline.responseLength + $1.enhanced.responseLength }
        // Per-row call counts are exact; sum only what was recorded.
        let calls = rows.compactMap(\.modelCalls).reduce(0, +)
        let run = ComparisonRun(
            id: UUID(),
            dataset: runDataset,
            config: runConfig,
            startedAt: runStartedAt,
            finishedAt: .now,
            rows: rows,
            totalProblems: total ?? rows.count,
            interrupted: true,
            metrics: RunMetrics(
                wallTime: wallTime,
                totalResponseCharacters: characters,
                charactersPerSecond: wallTime > 0 ? Double(characters) / wallTime : 0,
                modelCalls: calls,
                batteryStart: runBatteryStart,
                batteryEnd: nil,
                peakThermalState: ProcessInfo.processInfo.thermalState == .nominal ? "nominal" : "fair"))
        try? ComparisonStore.save(run)
        refreshSavedRuns()
        accumulatedRows = []
        lastFinishedRunID = run.id
    }

    func dismissRunResult() {
        runState = .idle
    }

    func delete(_ run: ComparisonRun) {
        ComparisonStore.delete(run)
        refreshSavedRuns()
    }
}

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
    private var runTask: Task<Void, Never>?
    private var stopper: RunStopper?

    var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    // MARK: - Saved runs

    private(set) var savedRuns: [ComparisonRun] = []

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

        let engine = ComparisonEngine(generator: AppleFMBackend(), probe: DeviceMetricsProbe())
        let stopper = RunStopper()
        self.stopper = stopper
        var progress = RunProgress(total: problems.count, startedAt: .now)
        runState = .running(progress)
        showRunSheet = true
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
                    case .row(_, let row, let baseline, let enhanced):
                        progress.completed += 1
                        progress.baselineCorrect = baseline
                        progress.enhancedCorrect = enhanced
                        progress.latestRow = row
                        self.runState = .running(progress)
                    case .finished(let run):
                        try? ComparisonStore.save(run)
                        self.refreshSavedRuns()
                        self.runState = .idle
                        self.showRunSheet = false
                        self.lastFinishedRunID = run.id
                    }
                }
            } catch {
                await MainActor.run {
                    self?.runState = .failed(error.localizedDescription)
                    self?.showRunSheet = false
                }
            }
        }
    }

    /// Graceful stop: the in-flight problem finishes, the partial run is
    /// saved and shown like any completed run (marked interrupted).
    func stopRun() {
        let stopper = self.stopper
        Task { await stopper?.stop() }
    }

    func dismissRunResult() {
        runState = .idle
    }

    func delete(_ run: ComparisonRun) {
        ComparisonStore.delete(run)
        refreshSavedRuns()
    }
}

import ReasoningKit
import SwiftUI

/// ReasoningLab — a self-contained demo of how far inference-time technique
/// can push Apple's built-in on-device model on MATH-500.
///
/// Everything runs on-device: the model (Foundation Models), the dataset
/// (bundled MATH-500), the verifier (ReasoningKit's port of the book's
/// grader), and the math rendering (bundled KaTeX). No network.
@main
struct ReasoningLabApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .task {
                    // Battery metrics need monitoring on before first read.
                    UIDevice.current.isBatteryMonitoringEnabled = true
                    #if DEBUG
                    // Smoke-test hook: the simulator can't synthesize taps, so
                    // `SIMCTL_CHILD_REASONINGLAB_AUTOSTART=<mode>` starts a run
                    // on launch. Two modes, both DEBUG-only:
                    //   fast — real backend, minimal config (fails fast in the
                    //          simulator, which is itself worth seeing)
                    //   demo — scripted stand-in, so the live worksheet renders
                    //          where no model is reachable (`just lab-demo`)
                    if let mode = ProcessInfo.processInfo.environment["REASONINGLAB_AUTOSTART"] {
                        if mode == "fast" || mode == "demo" {
                            model.config = TechniqueConfig(
                                cotEnabled: true,
                                selfConsistencyEnabled: false,
                                bestOfNEnabled: false,
                                refinementEnabled: false,
                                maxNewTokens: 256)
                        }
                        model.useDemoGenerator = (mode == "demo" || mode == "resume")
                        model.startRun()
                        if mode == "resume" {
                            // Force-stop partway, then pick the partial run
                            // back up — the whole resume path, unattended.
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(8))
                                model.forceStopRun()
                                try? await Task.sleep(for: .seconds(2))
                                if let partial = model.savedRuns.first(where: model.isResumable) {
                                    model.resume(partial)
                                }
                            }
                        }
                    }
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    // iOS suspends the app once it leaves the foreground, which
                    // stalls the run — bank the graded rows before that.
                    if phase != .active { model.handleLeavingForeground() }
                }
        }
    }
}

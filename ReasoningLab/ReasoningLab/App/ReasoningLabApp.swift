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

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .task {
                    // Battery metrics need monitoring on before first read.
                    UIDevice.current.isBatteryMonitoringEnabled = true
                    #if DEBUG
                    // Smoke-test hook: the simulator can't synthesize taps, so
                    // `SIMCTL_CHILD_REASONINGLAB_AUTOSTART=fast` starts a
                    // minimal run automatically. Debug builds only.
                    if let mode = ProcessInfo.processInfo.environment["REASONINGLAB_AUTOSTART"] {
                        if mode == "fast" || mode == "demo" {
                            model.config = TechniqueConfig(
                                cotEnabled: true,
                                selfConsistencyEnabled: false,
                                bestOfNEnabled: false,
                                refinementEnabled: false,
                                maxNewTokens: 256)
                        }
                        model.useDemoGenerator = (mode == "demo")
                        model.startRun()
                    }
                    #endif
                }
        }
    }
}

import SwiftUI
import SwiftData

@main
struct PocketLLMApp: App {
    private let container: ModelContainer?
    @State private var settings: AppSettings
    @State private var store: ChatStore?

    init() {
        // Under XCTest the host app boots too. Creating a second `ModelContainer`
        // for the same schema (the tests make their own) traps SwiftData, so the
        // host app skips its store entirely and renders nothing during tests.
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let settings = AppSettings()
        _settings = State(initialValue: settings)

        guard !isTesting else {
            self.container = nil
            _store = State(initialValue: nil)
            return
        }

        let container: ModelContainer
        do {
            container = try ModelContainer(
                for: ChatSession.self, ChatMessage.self, MCPServerConfig.self)
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
        let store = ChatStore(context: container.mainContext)
        store.resetInterruptedStreams()

        self.container = container
        _store = State(initialValue: store)
    }

    var body: some Scene {
        WindowGroup {
            if let store, let container {
                RootView()
                    .environment(settings)
                    .environment(store)
                    .modelContainer(container)
            } else {
                // Test host: no UI, no SwiftData container.
                Color.clear
            }
        }
    }
}

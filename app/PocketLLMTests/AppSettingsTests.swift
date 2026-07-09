import XCTest
@testable import PocketLLM

/// App-wide defaults persistence. Uses an isolated UserDefaults suite so it
/// never touches real app defaults (reference-app pattern).
final class AppSettingsTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "AppSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testDefaultReasoningIsModerate() {
        XCTAssertEqual(AppSettings(defaults: makeDefaults()).defaultReasoning, .moderate)
    }

    func testReasoningPersistsAcrossReload() {
        let defaults = makeDefaults()
        AppSettings(defaults: defaults).defaultReasoning = .deep
        XCTAssertEqual(AppSettings(defaults: defaults).defaultReasoning, .deep)
    }

    func testInstructionsPersistAcrossReload() {
        let defaults = makeDefaults()
        AppSettings(defaults: defaults).defaultSystemInstructions = "Be terse."
        XCTAssertEqual(AppSettings(defaults: defaults).defaultSystemInstructions, "Be terse.")
    }

    func testInstructionsDefaultEmpty() {
        XCTAssertEqual(AppSettings(defaults: makeDefaults()).defaultSystemInstructions, "")
    }
}

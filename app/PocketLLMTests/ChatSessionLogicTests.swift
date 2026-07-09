import XCTest
@testable import PocketLLM

/// Pure `ChatSession` model logic, tested on unmanaged instances (no live
/// SwiftData container).
///
/// Container-backed flows — insert / save / `@Query` ordering — are verified by
/// running the app (create a chat, relaunch, confirm it persists). Instantiating
/// a `ModelContainer` inside XCTest traps SwiftData on the iOS 26/27 simulator
/// (a test-host issue unrelated to app behavior), so those paths are covered by
/// the app-level smoke test rather than here.
final class ChatSessionLogicTests: XCTestCase {
    func testEnabledServerIDsRoundTrip() {
        let session = ChatSession()
        let a = UUID(), b = UUID()

        XCTAssertTrue(session.enabledServerIDs.isEmpty)

        session.setServer(a, enabled: true)
        session.setServer(b, enabled: true)
        XCTAssertEqual(Set(session.enabledServerIDs), [a, b])
        XCTAssertTrue(session.isServerEnabled(a))

        session.setServer(a, enabled: false)
        XCTAssertEqual(session.enabledServerIDs, [b])
        XCTAssertFalse(session.isServerEnabled(a))
    }

    func testSetServerIsIdempotent() {
        let session = ChatSession()
        let a = UUID()
        session.setServer(a, enabled: true)
        session.setServer(a, enabled: true)
        XCTAssertEqual(session.enabledServerIDs, [a])
    }

    func testReasoningEffortGetSet() {
        let session = ChatSession(reasoning: .light)
        XCTAssertEqual(session.reasoningEffort, .light)

        session.reasoningEffort = .deep
        XCTAssertEqual(session.reasoningEffort, .deep)
        XCTAssertEqual(session.reasoningEffortRaw, "deep")
    }

    func testInitCarriesFields() {
        let session = ChatSession(title: "Trip ideas",
                                  systemInstructions: "Be concise.",
                                  reasoning: .moderate)
        XCTAssertEqual(session.title, "Trip ideas")
        XCTAssertEqual(session.systemInstructions, "Be concise.")
        XCTAssertEqual(session.reasoningEffort, .moderate)
        XCTAssertTrue(session.enabledServerIDs.isEmpty)
    }
}

import XCTest
import FoundationModels
@testable import PocketLLM

/// Reasoning-effort enum and its mapping to the SDK reasoning level.
final class ReasoningEffortTests: XCTestCase {
    func testRawValueRoundTrips() {
        for effort in ReasoningEffort.allCases {
            XCTAssertEqual(ReasoningEffort(rawValue: effort.rawValue), effort)
        }
    }

    func testDefaultIsModerate() {
        XCTAssertEqual(ReasoningEffort.default, .moderate)
    }

    func testCasesInOrder() {
        XCTAssertEqual(ReasoningEffort.allCases, [.light, .moderate, .deep])
    }

    func testSDKLevelMapping() {
        XCTAssertEqual(ReasoningEffort.light.sdkLevel, .light)
        XCTAssertEqual(ReasoningEffort.moderate.sdkLevel, .moderate)
        XCTAssertEqual(ReasoningEffort.deep.sdkLevel, .deep)
    }
}

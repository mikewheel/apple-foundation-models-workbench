import XCTest
import FoundationModels
@testable import PocketLLM

/// The model's generated arguments (`GeneratedContent`) → MCP `Value` conversion,
/// asserted through `argumentsJSON` so the test bundle doesn't have to link the
/// MCP module (it's already in the host app).
final class GeneratedContentBridgeTests: XCTestCase {
    private func convert(_ json: String) throws -> [String: Any] {
        let content = try GeneratedContent(json: json)
        let out = MCPBridgeTool.argumentsJSON(from: content)
        let object = try JSONSerialization.jsonObject(with: Data(out.utf8))
        return object as? [String: Any] ?? [:]
    }

    func testScalarAndNestedConversion() throws {
        let dict = try convert(#"{"city":"Paris","days":3,"metric":true,"tags":["a","b"],"nested":{"x":null}}"#)
        XCTAssertEqual(dict["city"] as? String, "Paris")
        XCTAssertEqual(dict["days"] as? Int, 3)                     // integral double → Int
        XCTAssertEqual(dict["metric"] as? Bool, true)
        XCTAssertEqual(dict["tags"] as? [String], ["a", "b"])
        XCTAssertTrue((dict["nested"] as? [String: Any])?["x"] is NSNull)
    }

    func testFractionalNumberStaysDouble() throws {
        let dict = try convert(#"{"ratio":1.5}"#)
        XCTAssertEqual(dict["ratio"] as? Double, 1.5)
    }

    func testEmptyObject() throws {
        let dict = try convert("{}")
        XCTAssertTrue(dict.isEmpty)
    }
}

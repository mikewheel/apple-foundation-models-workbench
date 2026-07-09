import XCTest
import FoundationModels
@testable import PocketLLM

/// JSON-Schema → GenerationSchema conversion and identifier sanitizing.
final class SchemaBridgeTests: XCTestCase {
    func testSanitize() {
        XCTAssertEqual(SchemaBridge.sanitize("get-weather"), "get_weather")
        XCTAssertEqual(SchemaBridge.sanitize("weather!!tool"), "weather_tool")
        XCTAssertEqual(SchemaBridge.sanitize("123abc"), "n123abc")
        XCTAssertEqual(SchemaBridge.sanitize(""), "field")
        XCTAssertEqual(SchemaBridge.sanitize("  spaced out  "), "spaced_out")
        XCTAssertEqual(SchemaBridge.sanitize("already_ok"), "already_ok")
    }

    func testSanitizeCapsLength() {
        XCTAssertLessThanOrEqual(SchemaBridge.sanitize(String(repeating: "a", count: 100)).count, 48)
    }

    func testObjectSchemaBuildsAndKeepsPropertyNames() throws {
        let json = """
        {"type":"object",
         "properties":{
            "city":{"type":"string","description":"City name"},
            "days":{"type":"integer","minimum":1},
            "unit":{"type":"string","enum":["celsius","fahrenheit"]}
         },
         "required":["city"]}
        """
        let schema = try SchemaBridge.makeSchema(fromJSON: json, rootName: "get_weather")
        let encoded = String(decoding: try JSONEncoder().encode(schema), as: UTF8.self)
        let described = encoded + "\n" + schema.debugDescription
        XCTAssertTrue(described.contains("city"))
        XCTAssertTrue(described.contains("unit"))
    }

    func testEmptyObjectBuilds() {
        XCTAssertNoThrow(try SchemaBridge.makeSchema(
            fromJSON: #"{"type":"object","properties":{}}"#, rootName: "no_args"))
    }

    func testNestedAndArrayBuild() {
        let json = """
        {"type":"object","properties":{
          "items":{"type":"array","items":{"type":"string"}},
          "filter":{"type":"object","properties":{"tag":{"type":"string"}}}
        }}
        """
        XCTAssertNoThrow(try SchemaBridge.makeSchema(fromJSON: json, rootName: "search"))
    }

    func testMalformedConstructsDegradeGracefully() {
        // Missing type / union constructs must not throw — they degrade to
        // documented string fields rather than failing the whole tool.
        let json = """
        {"type":"object","properties":{
          "anything":{},
          "choice":{"oneOf":[{"type":"string"},{"type":"integer"}]},
          "loose":{"additionalProperties":true}
        }}
        """
        XCTAssertNoThrow(try SchemaBridge.makeSchema(fromJSON: json, rootName: "loose_tool"))
    }
}

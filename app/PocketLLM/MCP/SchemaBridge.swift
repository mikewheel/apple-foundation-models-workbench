import Foundation
import FoundationModels
import MCP

/// Converts an MCP tool's JSON-Schema `inputSchema` (delivered as an `MCP.Value`)
/// into a FoundationModels `GenerationSchema`, so a tool discovered at runtime
/// can drive the on-device model's constrained decoding. Also provides the name
/// sanitizing used to make tool/type identifiers grammar-safe and unique.
///
/// Design choices (see the plan's "FM ↔ MCP bridge" section):
/// - Nested objects nest *inline*; we never use `dependencies`/`referenceTo`,
///   which avoids the whole `undefinedReferences`/`duplicateType` error class
///   for the common case.
/// - Anything we can't faithfully represent (unions, `additionalProperties`,
///   missing type, over-deep nesting) degrades to a documented free-form string
///   rather than throwing — a tool is only dropped if `GenerationSchema` itself
///   rejects the whole thing.
enum SchemaBridge {
    /// Max nesting depth before a node is flattened to a free-form JSON string.
    /// Keeps the generated grammar from exploding on deep server schemas.
    static let maxDepth = 4

    /// Convenience: build a schema from a raw JSON-Schema string (decodes to
    /// `MCP.Value` first). Handy for tests and previews.
    static func makeSchema(fromJSON jsonString: String, rootName: String) throws -> GenerationSchema {
        let value = try JSONDecoder().decode(MCP.Value.self, from: Data(jsonString.utf8))
        return try makeSchema(from: value, rootName: rootName)
    }

    /// Build a `GenerationSchema` for a tool whose top-level input schema is
    /// `schema`. `rootName` must already be sanitized and unique.
    static func makeSchema(from schema: MCP.Value, rootName: String) throws -> GenerationSchema {
        // A tool's parameters are always an object; force the root through the
        // object path so a malformed/absent top-level type can't produce a
        // primitive root (which the parameters schema won't accept).
        let obj = schema.objectValue ?? [:]
        let root = objectSchema(obj, name: rootName, description: obj["description"]?.stringValue, depth: 0)
        return try GenerationSchema(root: root, dependencies: [])
    }

    // MARK: - Recursive conversion

    private static func dynamicSchema(from value: MCP.Value, name: String, depth: Int) -> DynamicGenerationSchema {
        if depth >= maxDepth {
            return stringPrimitive()
        }
        guard let obj = value.objectValue else {
            return stringPrimitive()
        }

        let description = obj["description"]?.stringValue

        switch schemaType(of: obj) {
        case "object":
            return objectSchema(obj, name: name, description: description, depth: depth)

        case "array":
            let items = obj["items"] ?? .object([:])
            let element = dynamicSchema(from: items, name: name + "_item", depth: depth + 1)
            return DynamicGenerationSchema(arrayOf: element,
                                           minimumElements: obj["minItems"]?.intValue,
                                           maximumElements: obj["maxItems"]?.intValue)

        case "string":
            if let cases = stringEnumCases(obj) {
                return DynamicGenerationSchema(name: name, description: description, anyOf: cases)
            }
            return stringPrimitive()

        case "integer":
            return DynamicGenerationSchema(type: Int.self)

        case "number":
            return DynamicGenerationSchema(type: Double.self)

        case "boolean":
            return DynamicGenerationSchema(type: Bool.self)

        default:
            // Unknown / union / missing type. If it declares properties, honor
            // them as an object; otherwise accept a free-form string.
            if obj["properties"]?.objectValue != nil {
                return objectSchema(obj, name: name, description: description, depth: depth)
            }
            return stringPrimitive()
        }
    }

    private static func objectSchema(_ obj: [String: MCP.Value],
                                     name: String,
                                     description: String?,
                                     depth: Int) -> DynamicGenerationSchema {
        let properties = obj["properties"]?.objectValue ?? [:]
        let required = Set((obj["required"]?.arrayValue ?? []).compactMap { $0.stringValue })

        var props: [DynamicGenerationSchema.Property] = []
        // Deterministic property order → stable schemas (and stable tests).
        for key in properties.keys.sorted() {
            guard let spec = properties[key] else { continue }
            // The property *name* is the literal JSON key the model must emit and
            // we forward to the server — never sanitized. Only the child *type
            // name* (an internal identifier) is sanitized/pathed for uniqueness.
            let childTypeName = name + "_" + sanitize(key)
            let childSchema = dynamicSchema(from: spec, name: childTypeName, depth: depth + 1)
            props.append(DynamicGenerationSchema.Property(
                name: key,
                description: spec.objectValue?["description"]?.stringValue,
                schema: childSchema,
                isOptional: !required.contains(key)))
        }
        return DynamicGenerationSchema(name: name, description: description, properties: props)
    }

    // MARK: - Helpers

    /// A permissive string node. FoundationModels primitives carry no
    /// description slot, so any documentation rides on the enclosing property.
    private static func stringPrimitive() -> DynamicGenerationSchema {
        DynamicGenerationSchema(type: String.self)
    }

    /// The declared JSON-Schema `type`. Handles `type` given as an array such as
    /// `["string","null"]` by picking the first non-null entry.
    private static func schemaType(of obj: [String: MCP.Value]) -> String? {
        if let t = obj["type"]?.stringValue { return t }
        if let arr = obj["type"]?.arrayValue {
            return arr.compactMap { $0.stringValue }.first { $0 != "null" }
        }
        return nil
    }

    /// The `enum` values, but only if every one is a string (FoundationModels'
    /// `anyOf` enums are string-only). Numeric/mixed enums return nil and the
    /// node falls back to a plain primitive.
    private static func stringEnumCases(_ obj: [String: MCP.Value]) -> [String]? {
        guard let raw = obj["enum"]?.arrayValue else { return nil }
        let cases = raw.compactMap { $0.stringValue }
        return (cases.count == raw.count && !cases.isEmpty) ? cases : nil
    }

    /// Reduce an arbitrary string to a grammar-safe identifier: ASCII letters,
    /// digits and underscore only; collapse runs; never empty; never leading digit.
    static func sanitize(_ raw: String) -> String {
        var out = ""
        for ch in raw {
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_") {
                out.append(ch)
            } else if !out.hasSuffix("_") {
                out.append("_")
            }
        }
        while out.hasPrefix("_") { out.removeFirst() }
        while out.hasSuffix("_") { out.removeLast() }
        if out.isEmpty { out = "field" }
        if let first = out.first, first.isNumber { out = "n" + out }
        return String(out.prefix(48))
    }
}

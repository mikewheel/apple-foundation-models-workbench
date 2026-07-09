import Foundation
import FoundationModels
import MCP

/// A single MCP tool exposed to the on-device model through the FoundationModels
/// `Tool` protocol. `Arguments = GeneratedContent` (the only way to accept a
/// schema known solely at runtime) and `Output = String`.
///
/// When the model decides to call this tool, FoundationModels invokes `call`
/// off the main actor with the generated arguments; we translate them to MCP
/// `Value`s, hand them to the injected dispatcher (which talks to the `MCPClient`
/// actor), and return the tool's text back to the model.
struct MCPBridgeTool: FoundationModels.Tool {
    typealias Arguments = GeneratedContent
    typealias Output = String

    let name: String
    let description: String
    let parameters: GenerationSchema

    /// Performs the real MCP call. Captures the `MCPClient` actor, the server
    /// ref, and the tool's *real* (unsanitized) name — all Sendable.
    let invoke: @Sendable (_ arguments: [String: MCP.Value]) async throws -> String

    func call(arguments: GeneratedContent) async throws -> String {
        let args = Self.mcpValue(from: arguments).objectValue ?? [:]
        do {
            return try await invoke(args)
        } catch {
            // Surface the failure as tool output so a flaky server makes the
            // model apologize/retry rather than aborting the whole turn.
            return "The tool call failed: \(error.localizedDescription)"
        }
    }

    /// Translate FoundationModels `GeneratedContent` into an MCP `Value`.
    /// Integral doubles collapse to `.int` since the model emits all numbers as
    /// doubles but most tools expect integers where the schema said so.
    static func mcpValue(from content: GeneratedContent) -> MCP.Value {
        switch content.kind {
        case .null:
            return .null
        case .bool(let b):
            return .bool(b)
        case .number(let d):
            if d.rounded() == d, abs(d) < 9_007_199_254_740_992 { return .int(Int(d)) }
            return .double(d)
        case .string(let s):
            return .string(s)
        case .array(let items):
            return .array(items.map { mcpValue(from: $0) })
        case .structure(let properties, let orderedKeys):
            var object: [String: MCP.Value] = [:]
            for key in orderedKeys {
                if let value = properties[key] {
                    object[key] = mcpValue(from: value)
                }
            }
            return .object(object)
        @unknown default:
            return .null
        }
    }

    /// The generated arguments as the normalized JSON that would be sent to the
    /// server. Exposed for tests/previews so callers don't need to name `MCP`.
    static func argumentsJSON(from content: GeneratedContent) -> String {
        let value = mcpValue(from: content)
        guard let data = try? JSONEncoder().encode(value),
              let string = String(data: data, encoding: .utf8)
        else { return "{}" }
        return string
    }
}

/// Builds the `[any Tool]` array for a chat from its enabled servers. This is
/// where MCP tool listing + schema conversion + name de-duplication happen.
enum MCPToolProvider {
    struct Result {
        var tools: [any FoundationModels.Tool] = []
        /// Per-server failures (couldn't connect / list), to surface in the UI.
        var errors: [(server: MCPServerRef, error: Error)] = []
        /// Tools dropped because their schema wouldn't convert.
        var droppedToolNames: [String] = []
    }

    static func makeTools(for refs: [MCPServerRef], client: MCPClient) async -> Result {
        var result = Result()
        var usedNames = Set<String>()

        for ref in refs {
            do {
                let mcpTools = try await client.listTools(for: ref)
                for mcpTool in mcpTools {
                    let modelName = uniqueName(server: ref, tool: mcpTool.name, used: &usedNames)
                    guard let schema = try? SchemaBridge.makeSchema(from: mcpTool.inputSchema, rootName: modelName) else {
                        result.droppedToolNames.append(mcpTool.name)
                        continue
                    }
                    let realName = mcpTool.name
                    let serverRef = ref
                    let bridge = MCPBridgeTool(
                        name: modelName,
                        description: toolDescription(mcpTool),
                        parameters: schema,
                        invoke: { arguments in
                            try await client.callTool(ref: serverRef, name: realName, arguments: arguments)
                        })
                    result.tools.append(bridge)
                }
            } catch {
                result.errors.append((server: ref, error: error))
            }
        }
        return result
    }

    private static func toolDescription(_ tool: MCP.Tool) -> String {
        let raw = (tool.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Calls the \(tool.name) tool." : raw
    }

    /// `<serverSlug>_<toolName>`, sanitized and de-duplicated across all enabled
    /// servers so no two tools share a model-facing name.
    private static func uniqueName(server: MCPServerRef, tool: String, used: inout Set<String>) -> String {
        let slug = SchemaBridge.sanitize(server.name)
        let base = SchemaBridge.sanitize(tool)
        var candidate = "\(slug)_\(base)"
        var n = 2
        while used.contains(candidate) {
            candidate = "\(slug)_\(base)_\(n)"
            n += 1
        }
        used.insert(candidate)
        return candidate
    }
}

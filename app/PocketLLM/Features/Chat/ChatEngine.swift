import Foundation
import FoundationModels

/// A Sendable snapshot of one prior message, used to rebuild a `Transcript` so
/// a reopened chat keeps its conversational context across app launches.
struct TranscriptTurn: Sendable {
    let role: MessageRole
    let text: String
}

enum ChatEngineError: LocalizedError {
    case notPrepared

    var errorDescription: String? {
        switch self {
        case .notPrepared: return "The chat engine isn't ready yet."
        }
    }
}

/// Owns the on-device `LanguageModelSession` for one chat and drives streaming
/// generation. Reasoning level is applied per request; system instructions, the
/// MCP tool set, and the conversation transcript are baked into the session and
/// only rebuilt when they change (rebuilding re-lists MCP tools over the network).
@MainActor
final class ChatEngine {
    /// Warnings from the last tool build — servers that couldn't be reached or
    /// tools dropped for unconvertible schemas. Surfaced in the chat UI.
    private(set) var toolWarnings: [String] = []

    private var session: LanguageModelSession?
    private var builtSignature: String?
    private let mcpClient: MCPClient

    init(mcpClient: MCPClient = .shared) {
        self.mcpClient = mcpClient
    }

    var isResponding: Bool { session?.isResponding ?? false }

    /// Ensure a session exists that matches the given configuration. Rebuilds
    /// (and re-lists MCP tools) only when the instructions or the enabled-server
    /// set change; otherwise the existing session — with its accumulated context
    /// — is reused.
    func ensureSession(instructions: String,
                       serverRefs: [MCPServerRef],
                       history: [TranscriptTurn]) async {
        let signature = Self.signature(instructions: instructions, servers: serverRefs)
        if session != nil, signature == builtSignature { return }

        var warnings: [String] = []
        var tools: [any Tool] = []
        if !serverRefs.isEmpty {
            // Only offer tools if the on-device model supports tool calling —
            // otherwise the framework raises `unsupportedCapability(.toolCalling)`.
            if SystemLanguageModel.default.capabilities.contains(.toolCalling) {
                let result = await MCPToolProvider.makeTools(for: serverRefs, client: mcpClient)
                tools = result.tools
                for item in result.errors {
                    warnings.append("\(item.server.name): \(item.error.localizedDescription)")
                }
                if !result.droppedToolNames.isEmpty {
                    warnings.append("Skipped \(result.droppedToolNames.count) tool(s) with unsupported input schemas.")
                }
            } else {
                warnings.append("This device's on-device model doesn't support tool calling, so MCP tools are unavailable here.")
            }
        }
        toolWarnings = warnings

        let transcript = Self.buildTranscript(instructions: instructions, history: history)
        session = LanguageModelSession(model: .default, tools: tools, transcript: transcript)
        builtSignature = signature
    }

    /// Force a rebuild on the next `ensureSession` (after config edits).
    func invalidate() {
        session = nil
        builtSignature = nil
    }

    /// Begin streaming a response to `prompt` at the given reasoning level. The
    /// caller iterates the returned stream; each snapshot's `content` is the
    /// cumulative assistant text and `transcriptEntries` carry any tool calls
    /// and reasoning the framework performed inside this one call.
    func streamResponse(to prompt: String,
                        reasoning: ReasoningEffort) throws -> LanguageModelSession.ResponseStream<String> {
        guard let session else { throw ChatEngineError.notPrepared }
        // Only request a reasoning level if the model supports reasoning;
        // otherwise the framework raises `unsupportedCapability(.reasoning)`.
        // (The small on-device model typically lacks reasoning modes — those are
        // a larger-/cloud-model feature.)
        let contextOptions: ContextOptions
        if SystemLanguageModel.default.capabilities.contains(.reasoning) {
            contextOptions = ContextOptions(reasoningLevel: reasoning.sdkLevel)
        } else {
            contextOptions = ContextOptions()
        }
        return session.streamResponse(
            to: prompt,
            options: GenerationOptions(),
            contextOptions: contextOptions)
    }

    /// Whether the on-device model on this device supports reasoning levels.
    var reasoningSupported: Bool {
        SystemLanguageModel.default.capabilities.contains(.reasoning)
    }

    // MARK: - Transcript rebuild

    private static func buildTranscript(instructions: String, history: [TranscriptTurn]) -> Transcript {
        var entries: [Transcript.Entry] = []
        let persona = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let personaText = persona.isEmpty
            ? "You are a helpful assistant running privately, on-device."
            : persona
        entries.append(.instructions(.init(
            segments: [.text(.init(content: personaText))],
            toolDefinitions: [])))

        for turn in history {
            switch turn.role {
            case .user:
                entries.append(.prompt(.init(segments: [.text(.init(content: turn.text))])))
            case .assistant:
                entries.append(.response(.init(assetIDs: [], segments: [.text(.init(content: turn.text))])))
            case .tool:
                // Tool rows are a UI record; they're replayed as part of the
                // assistant's answer, not re-fed as separate model turns.
                continue
            }
        }
        return Transcript(entries: entries)
    }

    private static func signature(instructions: String, servers: [MCPServerRef]) -> String {
        let ids = servers.map { $0.id.uuidString }.sorted().joined(separator: ",")
        return instructions + "\u{1F}" + ids
    }
}

extension ReasoningEffort {
    /// Map to the SDK reasoning level (iOS 27+).
    var sdkLevel: ContextOptions.ReasoningLevel {
        switch self {
        case .light:    return .light
        case .moderate: return .moderate
        case .deep:     return .deep
        }
    }
}

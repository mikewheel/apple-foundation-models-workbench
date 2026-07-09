import Foundation
import SwiftData

/// Central owner of SwiftData writes, wrapping the main-actor `ModelContext`.
/// Views observe with `@Query`; mutation flows through here so ordering,
/// timestamps, and stream-crash recovery stay in one place. Mirrors the
/// reference app's `EventStore`.
@MainActor
@Observable
final class ChatStore {
    let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func save() {
        do { try context.save() }
        catch { print("[ChatStore] save failed: \(error)") }
    }

    // MARK: - Sessions

    @discardableResult
    func createSession(defaultInstructions: String, defaultReasoning: ReasoningEffort) -> ChatSession {
        let session = ChatSession(title: "New Chat",
                                  systemInstructions: defaultInstructions,
                                  reasoning: defaultReasoning)
        context.insert(session)
        save()
        return session
    }

    func delete(_ session: ChatSession) {
        context.delete(session)
        save()
    }

    func rename(_ session: ChatSession, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        session.title = trimmed.isEmpty ? "New Chat" : trimmed
        session.updatedAt = Date()
        save()
    }

    func touch(_ session: ChatSession) {
        session.updatedAt = Date()
        save()
    }

    // MARK: - Messages

    @discardableResult
    func appendMessage(to session: ChatSession,
                       role: MessageRole,
                       text: String,
                       isStreaming: Bool = false,
                       toolName: String? = nil,
                       toolDetailJSON: String? = nil) -> ChatMessage {
        let order = (session.messages.map(\.orderIndex).max() ?? -1) + 1
        let message = ChatMessage(role: role,
                                  text: text,
                                  orderIndex: order,
                                  isStreaming: isStreaming,
                                  toolName: toolName,
                                  toolDetailJSON: toolDetailJSON)
        message.session = session
        context.insert(message)
        session.updatedAt = Date()
        save()
        return message
    }

    /// Give a chat a title from its first user message if it's still untitled.
    func autoTitleIfNeeded(_ session: ChatSession, from firstUserText: String) {
        guard session.title == "New Chat" else { return }
        let trimmed = firstUserText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.title = String(trimmed.prefix(48))
        save()
    }

    /// Repair messages left `isStreaming` by a crash/kill in a previous run so a
    /// half-written bubble doesn't linger as a ghost. Call once at launch.
    func resetInterruptedStreams() {
        let descriptor = FetchDescriptor<ChatMessage>(predicate: #Predicate { $0.isStreaming })
        let stuck = (try? context.fetch(descriptor)) ?? []
        guard !stuck.isEmpty else { return }
        for message in stuck {
            message.isStreaming = false
            if message.text.isEmpty { message.text = "(interrupted)" }
        }
        save()
    }

    // MARK: - Server resolution

    /// The app-level servers enabled for a chat, as Sendable refs (tokens pulled
    /// from the Keychain). Stale IDs (server since deleted/disabled) drop out.
    func enabledServerRefs(for session: ChatSession) -> [MCPServerRef] {
        let descriptor = FetchDescriptor<MCPServerConfig>()
        let all = (try? context.fetch(descriptor)) ?? []
        return all
            .filter { $0.enabledAppLevel && session.enabledServerIDs.contains($0.id) }
            .compactMap { MCPServerRef($0) }
    }
}

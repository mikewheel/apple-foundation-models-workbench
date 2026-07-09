import Foundation
import SwiftData

/// One conversation, persisted on disk via SwiftData. Holds its own system
/// instructions and reasoning effort (seeded from `AppSettings` defaults at
/// creation, then independently editable per chat) plus the set of app-level
/// MCP servers enabled for it.
@Model
final class ChatSession {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    /// System prompt for this chat. Empty means "use a generic assistant persona".
    var systemInstructions: String
    var reasoningEffortRaw: String
    /// Comma-joined UUID strings of the app-level `MCPServerConfig`s enabled for
    /// *this* chat. Stored as a plain `String` (SwiftData-safe) rather than a
    /// `[UUID]` array, which can trap the store. Servers live app-wide; a session
    /// opts into a subset. Stale IDs (server deleted) are harmless — they're
    /// intersected with the live server set at runtime.
    private var enabledServerIDsRaw: String

    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.session)
    var messages: [ChatMessage]

    init(title: String = "New Chat",
         systemInstructions: String = "",
         reasoning: ReasoningEffort = .default,
         enabledServerIDs: [UUID] = []) {
        let now = Date()
        self.id = UUID()
        self.title = title
        self.createdAt = now
        self.updatedAt = now
        self.systemInstructions = systemInstructions
        self.reasoningEffortRaw = reasoning.rawValue
        self.enabledServerIDsRaw = enabledServerIDs.map(\.uuidString).joined(separator: ",")
        self.messages = []
    }

    var reasoningEffort: ReasoningEffort {
        get { ReasoningEffort(rawValue: reasoningEffortRaw) ?? .default }
        set { reasoningEffortRaw = newValue.rawValue }
    }

    /// The enabled app-level server IDs (UUIDs are round-tripped through the
    /// stored comma-joined string).
    var enabledServerIDs: [UUID] {
        get {
            enabledServerIDsRaw
                .split(separator: ",")
                .compactMap { UUID(uuidString: String($0)) }
        }
        set { enabledServerIDsRaw = newValue.map(\.uuidString).joined(separator: ",") }
    }

    /// Messages in stable display order. SwiftData to-many relationships are
    /// unordered, so we sort by the explicit `orderIndex`.
    var orderedMessages: [ChatMessage] {
        messages.sorted { $0.orderIndex < $1.orderIndex }
    }

    func isServerEnabled(_ id: UUID) -> Bool { enabledServerIDs.contains(id) }

    func setServer(_ id: UUID, enabled: Bool) {
        if enabled {
            if !enabledServerIDs.contains(id) { enabledServerIDs.append(id) }
        } else {
            enabledServerIDs.removeAll { $0 == id }
        }
    }
}

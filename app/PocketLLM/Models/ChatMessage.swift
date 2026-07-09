import Foundation
import SwiftData

/// A single message in a chat, persisted on disk. `orderIndex` gives a stable
/// ordering independent of SwiftData's unordered relationship storage.
@Model
final class ChatMessage {
    var id: UUID
    var roleRaw: String
    var text: String
    var createdAt: Date
    /// Monotonic position within the session (0-based). Assigned at append time.
    var orderIndex: Int

    /// True while the model is still streaming tokens into `text`. Flipped false
    /// when the turn finishes; a launch-time sweep repairs any left true by a crash.
    var isStreaming: Bool
    /// The model ran an explicit reasoning pass for this answer (iOS 27).
    var didReason: Bool
    /// Rough "how much it thought" signal — number of reasoning segments emitted.
    var reasoningSegments: Int

    /// For `.tool` messages: the tool the model invoked.
    var toolName: String?
    /// For `.tool` messages: a small JSON envelope of `{arguments, result}`.
    var toolDetailJSON: String?

    var session: ChatSession?

    init(role: MessageRole,
         text: String,
         orderIndex: Int,
         isStreaming: Bool = false,
         toolName: String? = nil,
         toolDetailJSON: String? = nil) {
        self.id = UUID()
        self.roleRaw = role.rawValue
        self.text = text
        self.createdAt = Date()
        self.orderIndex = orderIndex
        self.isStreaming = isStreaming
        self.didReason = false
        self.reasoningSegments = 0
        self.toolName = toolName
        self.toolDetailJSON = toolDetailJSON
    }

    var role: MessageRole {
        get { MessageRole(rawValue: roleRaw) ?? .assistant }
        set { roleRaw = newValue.rawValue }
    }
}

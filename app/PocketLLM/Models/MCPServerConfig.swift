import Foundation
import SwiftData

/// An MCP server registered at the app level. You paste a URL (and optionally a
/// bearer token, which is stored in the Keychain — never in the model). Each
/// chat session opts in via `ChatSession.enabledServerIDs`.
@Model
final class MCPServerConfig {
    var id: UUID
    var name: String
    var urlString: String
    /// Master switch. When off, the server is offered to no chat regardless of
    /// per-session toggles.
    var enabledAppLevel: Bool
    /// Whether a bearer token exists in the Keychain for this server (`id`).
    var hasAuth: Bool
    var createdAt: Date

    init(name: String,
         urlString: String,
         enabledAppLevel: Bool = true,
         hasAuth: Bool = false) {
        self.id = UUID()
        self.name = name
        self.urlString = urlString
        self.enabledAppLevel = enabledAppLevel
        self.hasAuth = hasAuth
        self.createdAt = Date()
    }

    /// A validated absolute URL, or nil if the string isn't a usable http(s) URL.
    var url: URL? {
        let s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty,
              let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { return nil }
        return url
    }

    /// A short display name that falls back to the URL host.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return url?.host ?? urlString
    }
}

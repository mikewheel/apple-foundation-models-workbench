import Foundation
import MCP

/// A Sendable snapshot of one server's connection info. Extracted from the
/// `@MainActor` SwiftData `MCPServerConfig` (which is not Sendable) before it
/// crosses into the `MCPClient` actor.
struct MCPServerRef: Sendable, Hashable {
    let id: UUID
    let name: String
    let url: URL
    let token: String?

    /// Build a ref from a persisted config, pulling any token from the Keychain.
    /// Returns nil if the config's URL isn't usable. Call on the main actor.
    @MainActor
    init?(_ config: MCPServerConfig) {
        guard let url = config.url else { return nil }
        self.id = config.id
        self.name = config.displayName
        self.url = url
        self.token = config.hasAuth ? KeychainStore.token(for: config.id) : nil
    }

    /// Direct init for the settings "Test connection" flow (before the server is
    /// necessarily saved).
    init(id: UUID, name: String, url: URL, token: String?) {
        self.id = id
        self.name = name
        self.url = url
        self.token = token
    }
}

enum MCPClientError: LocalizedError {
    case notConnected(String)

    var errorDescription: String? {
        switch self {
        case .notConnected(let reason): return reason
        }
    }
}

/// Owns the live MCP `Client` connections. One connected client is cached per
/// server id and reused across tool listings and calls. All state is actor-
/// isolated, so the off-main-actor `Tool.call` path can talk to it safely.
actor MCPClient {
    static let shared = MCPClient()

    private var clients: [UUID: Client] = [:]

    // MARK: - Connection

    private func connectedClient(for ref: MCPServerRef) async throws -> Client {
        if let existing = clients[ref.id] { return existing }
        let client = try await Self.freshClient(for: ref)
        clients[ref.id] = client
        return client
    }

    private static func freshClient(for ref: MCPServerRef) async throws -> Client {
        let client = Client(name: "PocketLLM", version: "0.1.0")
        let configuration = URLSessionConfiguration.default
        if let token = ref.token, !token.isEmpty {
            configuration.httpAdditionalHeaders = ["Authorization": "Bearer \(token)"]
        }
        let transport = HTTPClientTransport(endpoint: ref.url, configuration: configuration, streaming: true)
        _ = try await client.connect(transport: transport)
        return client
    }

    // MARK: - Tools

    /// List all tools a server exposes, following pagination cursors.
    func listTools(for ref: MCPServerRef) async throws -> [Tool] {
        let client = try await connectedClient(for: ref)
        var all: [Tool] = []
        var cursor: String? = nil
        repeat {
            let (tools, next) = try await client.listTools(cursor: cursor)
            all.append(contentsOf: tools)
            cursor = next
        } while cursor != nil
        return all
    }

    /// Invoke a tool and flatten its response to text for the model.
    func callTool(ref: MCPServerRef, name: String, arguments: [String: Value]?) async throws -> String {
        let client = try await connectedClient(for: ref)
        let (content, isError) = try await client.callTool(name: name, arguments: arguments)
        let text = content.compactMap { item -> String? in
            if case .text(let text, _, _) = item { return text }
            return nil
        }.joined(separator: "\n")

        if isError == true {
            return text.isEmpty ? "The tool reported an error." : "Tool error: \(text)"
        }
        return text.isEmpty ? "(the tool returned no textual content)" : text
    }

    /// Fresh connect + list for the settings "Test connection" button. Bypasses
    /// (and does not populate) the cache, so a bad token can't poison a reused
    /// connection. Returns the tool names discovered.
    func testConnection(ref: MCPServerRef) async throws -> [String] {
        let client = try await Self.freshClient(for: ref)
        defer { Task { await client.disconnect() } }
        var names: [String] = []
        var cursor: String? = nil
        repeat {
            let (tools, next) = try await client.listTools(cursor: cursor)
            names.append(contentsOf: tools.map(\.name))
            cursor = next
        } while cursor != nil
        return names
    }

    /// Drop and disconnect a cached client (after editing/deleting a server).
    func invalidate(_ id: UUID) async {
        if let client = clients.removeValue(forKey: id) {
            await client.disconnect()
        }
    }

    func invalidateAll() async {
        let existing = clients
        clients.removeAll()
        for (_, client) in existing {
            await client.disconnect()
        }
    }
}

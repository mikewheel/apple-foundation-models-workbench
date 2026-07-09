import Foundation
import Security

/// Tiny wrapper over the Keychain for MCP bearer tokens, keyed by the server's
/// `MCPServerConfig.id`. The SwiftData model only records `hasAuth: Bool`; the
/// secret itself never touches the store or UserDefaults.
enum KeychainStore {
    private static let service = "dev.mbw.PocketLLM.mcp-auth"

    /// Store (or, with `nil`/empty, clear) the bearer token for a server.
    @discardableResult
    static func setToken(_ token: String?, for id: UUID) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
        SecItemDelete(base as CFDictionary)

        guard let token, !token.isEmpty, let data = token.data(using: .utf8) else {
            return true // clearing counts as success
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func token(for id: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8)
        else { return nil }
        return token
    }

    static func deleteToken(for id: UUID) {
        setToken(nil, for: id)
    }
}

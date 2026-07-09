import Foundation

/// Who authored a chat message. Kept free of any FoundationModels/SwiftData
/// import so it stays trivially testable.
///
/// - `user`: something you typed.
/// - `assistant`: text the on-device model produced.
/// - `tool`: a record of an MCP tool the model invoked (name + args/result),
///   surfaced inline so you can see what the model did on your behalf.
enum MessageRole: String, Codable, CaseIterable, Sendable {
    case user
    case assistant
    case tool
}

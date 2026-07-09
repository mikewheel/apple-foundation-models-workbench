import Foundation

/// How hard to let the on-device model think before answering. Maps to
/// `ContextOptions.ReasoningLevel` on iOS 27 (the mapping lives in
/// `ChatEngine`, behind the FoundationModels import). Pure and testable — no
/// FoundationModels import here.
enum ReasoningEffort: String, Codable, CaseIterable, Identifiable, Sendable {
    case light
    case moderate
    case deep

    var id: String { rawValue }

    var label: String {
        switch self {
        case .light:    return "Light"
        case .moderate: return "Moderate"
        case .deep:     return "Deep"
        }
    }

    /// One-line hint shown under the picker.
    var detail: String {
        switch self {
        case .light:    return "Fast, minimal deliberation."
        case .moderate: return "Balanced speed and depth."
        case .deep:     return "Slower, thinks more before answering."
        }
    }

    static let `default`: ReasoningEffort = .moderate
}

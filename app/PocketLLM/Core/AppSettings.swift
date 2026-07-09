import Foundation
import Observation

/// App-wide defaults, persisted in `UserDefaults`. New chats seed their
/// per-session `systemInstructions` and `reasoningEffort` from these; changing
/// a default never retro-edits existing chats.
@Observable
final class AppSettings {
    var defaultReasoningRaw: String {
        didSet { defaults.set(defaultReasoningRaw, forKey: Key.defaultReasoning) }
    }
    var defaultSystemInstructions: String {
        didSet { defaults.set(defaultSystemInstructions, forKey: Key.defaultInstructions) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultReasoningRaw = defaults.string(forKey: Key.defaultReasoning) ?? ReasoningEffort.default.rawValue
        defaultSystemInstructions = defaults.string(forKey: Key.defaultInstructions) ?? ""
    }

    var defaultReasoning: ReasoningEffort {
        get { ReasoningEffort(rawValue: defaultReasoningRaw) ?? .default }
        set { defaultReasoningRaw = newValue.rawValue }
    }

    private enum Key {
        static let defaultReasoning = "settings.defaultReasoning"
        static let defaultInstructions = "settings.defaultSystemInstructions"
    }
}

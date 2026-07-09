import Foundation
import FoundationModels

/// Availability of the on-device model, mapped to user-facing text. Ported from
/// the reference app's `OnDeviceBackend.describe`. Purely a read of
/// `SystemLanguageModel.default.availability`, safe to call synchronously and
/// often (e.g. on every chat appear).
enum ModelAvailability: Equatable {
    case available
    case unavailable(String)

    static func current() -> ModelAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            return .unavailable(describe(reason))
        @unknown default:
            return .unavailable("The on-device model is unavailable.")
        }
    }

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var reason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }

    static func describe(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            return "This device isn't eligible for Apple Intelligence (needs A17 Pro / M-series or a recent iPad/Mac)."
        case .appleIntelligenceNotEnabled:
            return "Apple Intelligence is turned off. Enable it in Settings, then return here."
        case .modelNotReady:
            return "The on-device model is still downloading or preparing. Try again shortly."
        @unknown default:
            return "The on-device model is unavailable."
        }
    }
}

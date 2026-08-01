import Foundation
import ReasoningKit
import UIKit

/// UIDevice-backed battery + ProcessInfo thermal sampling. On the simulator
/// (and Macs) `batteryLevel` reports -1; that maps to nil so the metrics stay
/// honest rather than reporting a fake 100%.
struct DeviceMetricsProbe: MetricsProbe {
    func batteryLevel() async -> Double? {
        await MainActor.run {
            let level = UIDevice.current.batteryLevel
            return level >= 0 ? Double(level) : nil
        }
    }

    func thermalState() async -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

/// Availability of the on-device model, mirrored from PocketLLM's mapping so
/// the app can degrade with a clear banner instead of a dead Start button.
enum ModelAvailability {
    case available
    case unavailable(String)

    static func current() -> ModelAvailability {
        let backend = AppleFMBackend()
        switch backend.status {
        case .available:
            return .available
        case .deviceNotEligible:
            return .unavailable("This device isn't eligible for Apple Intelligence (needs A17 Pro / M-series).")
        case .notEnabled:
            return .unavailable("Apple Intelligence is turned off. Enable it in Settings, then return here.")
        case .modelNotReady:
            return .unavailable("The on-device model is still downloading or preparing. Try again shortly.")
        case .other(let reason):
            return .unavailable(reason)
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
}

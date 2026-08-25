import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The one place that reaches into Foundation Models' error types.
///
/// iOS/macOS 27 attaches a `metadata: [String: any Sendable]` dictionary and a
/// `debugDescription` to every `LanguageModelError` case. Both were being
/// dropped on the floor: the backend translated three cases into our own
/// vocabulary and let the rest through untouched, and the eval harness then
/// recorded `localizedDescription` — which, for an error carrying no localized
/// strings, is the same unhelpful sentence every time.
///
/// Everything here degrades to an empty result rather than failing to compile
/// on the 26 SDK, which is what `swift test` on the Mac still builds against.
enum FoundationModelsBridge {

    /// Foundation Models' own `metadata` for this error, or empty when the
    /// error is not one of its cases (or the SDK predates the type).
    static func metadata(of error: Error) -> [String: Any] {
        #if canImport(FoundationModels, _version: 2.0)
        if #available(iOS 27.0, macOS 27.0, *), let modern = error as? LanguageModelError {
            switch modern {
            case .contextSizeExceeded(let c): return c.metadata
            case .rateLimited(let c): return c.metadata
            case .guardrailViolation(let c): return c.metadata
            case .refusal(let c): return c.metadata
            case .unsupportedCapability(let c): return c.metadata
            case .unsupportedTranscriptContent(let c): return c.metadata
            case .unsupportedGenerationGuide(let c): return c.metadata
            case .unsupportedLanguageOrLocale(let c): return c.metadata
            case .timeout(let c): return c.metadata
            @unknown default: return [:]
            }
        }
        #endif
        return [:]
    }

    /// Foundation Models' `debugDescription` for this error, which is
    /// consistently more specific than `localizedDescription`.
    static func debugDescription(of error: Error) -> String? {
        #if canImport(FoundationModels, _version: 2.0)
        if #available(iOS 27.0, macOS 27.0, *), let modern = error as? LanguageModelError {
            switch modern {
            case .contextSizeExceeded(let c): return c.debugDescription
            case .rateLimited(let c): return c.debugDescription
            case .guardrailViolation(let c): return c.debugDescription
            case .refusal(let c): return c.debugDescription
            case .unsupportedCapability(let c): return c.debugDescription
            case .unsupportedTranscriptContent(let c): return c.debugDescription
            case .unsupportedGenerationGuide(let c): return c.debugDescription
            case .unsupportedLanguageOrLocale(let c): return c.debugDescription
            case .timeout(let c): return c.debugDescription
            @unknown default: return nil
            }
        }
        #endif
        return nil
    }
}

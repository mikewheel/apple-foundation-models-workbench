import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's built-in on-device model behind the Foundation Models framework —
/// the one backend in this project. Originally the demo app's single-turn
/// call, refactored to the `TextGenerator` protocol (ch. 1 amendment).
///
/// What this backend can never do is as load-bearing as what it can: no
/// logits, no logprobs, no token IDs, no weight swaps. `BackendRegistry`
/// declares exactly that, and Ch01's pin test keeps it honest.
public struct AppleFMBackend: TextGenerator {
    public let id: BackendID = .appleFM
    public var capabilities: BackendCapabilities { BackendRegistry.capabilities(for: .appleFM) }

    public init() {}

    /// Whether the FoundationModels framework exists at runtime on this OS.
    /// (Distinct from `status`: the framework can be present while the model
    /// is not ready or the device not eligible.)
    public static var isRuntimeAvailable: Bool {
        #if canImport(FoundationModels)
        return true
        #else
        return false
        #endif
    }

    /// Maps `SystemLanguageModel.default.availability` into `BackendStatus`
    /// (Ch01 test 1). Safe to call synchronously and often.
    public var status: BackendStatus {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .deviceNotEligible
            case .appleIntelligenceNotEnabled:
                return .notEnabled
            case .modelNotReady:
                return .modelNotReady
            @unknown default:
                return .other("Unknown unavailable reason: \(String(describing: reason))")
            }
        @unknown default:
            return .other("Unknown availability case")
        }
        #else
        return .other("FoundationModels framework is not available on this platform.")
        #endif
    }

    public func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        #if canImport(FoundationModels)
        // Fresh session per request: these are single-turn experiment calls,
        // not chat. (The app's multi-turn ChatEngine keeps its own sessions.)
        let session = LanguageModelSession(model: .default)
        let options = Self.generationOptions(for: req)
        let start = Date()
        do {
            let response = try await session.respond(to: req.prompt, options: options)
            let wallTime = Date().timeIntervalSince(start)
            return GenerationResult(
                text: response.content,
                tokenCount: nil, // The API hides tokens; nil is the honest value.
                wallTime: wallTime,
                tokensPerSecond: nil,
                sampling: req.sampling,
                backend: .appleFM,
                finishReason: nil
            )
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal:
                // The system model declined (plan §6.5). Surface as
                // `.refused` so the eval harness records its own verdict
                // category instead of counting a guardrail hit as "wrong".
                throw ReasoningKitError.refused(
                    error.errorDescription ?? String(describing: error))
            default:
                throw error
            }
        }
        #else
        throw ReasoningKitError.backendUnavailable(.appleFM, reason: "FoundationModels framework is not available on this platform.")
        #endif
    }

    public func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                #if canImport(FoundationModels)
                do {
                    let session = LanguageModelSession(model: .default)
                    let options = Self.generationOptions(for: req)
                    let start = Date()
                    var cumulative = ""
                    for try await snapshot in session.streamResponse(to: req.prompt, options: options) {
                        let text = snapshot.content
                        // Snapshots are cumulative; emit only the new suffix.
                        if text.count > cumulative.count {
                            continuation.yield(.delta(String(text.dropFirst(cumulative.count))))
                        }
                        cumulative = text
                    }
                    let wallTime = Date().timeIntervalSince(start)
                    continuation.yield(.completed(GenerationResult(
                        text: cumulative,
                        tokenCount: nil,
                        wallTime: wallTime,
                        tokensPerSecond: nil,
                        sampling: req.sampling,
                        backend: .appleFM,
                        finishReason: nil
                    )))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
                #else
                continuation.finish(throwing: ReasoningKitError.backendUnavailable(
                    .appleFM, reason: "FoundationModels framework is not available on this platform."))
                #endif
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    #if canImport(FoundationModels)
    /// Maps our `SamplingSpec` onto `GenerationOptions`. The knobs exist
    /// (greedy / temperature / top-p threshold / seed) but their internals are
    /// hidden: the book's §4.5 nucleus rule (is the boundary token included?)
    /// cannot be verified from outside — only characterized behaviorally.
    static func generationOptions(for req: GenerationRequest) -> GenerationOptions {
        switch req.sampling.mode {
        case .greedy:
            return GenerationOptions(
                sampling: .greedy,
                maximumResponseTokens: req.maxNewTokens)
        case .sampled(let temperature, let topP):
            let sampling: GenerationOptions.SamplingMode?
            if let topP {
                sampling = .random(probabilityThreshold: topP, seed: req.sampling.seed)
            } else if let seed = req.sampling.seed {
                // No nucleus filter requested, but a seed is: top-p 1.0 keeps
                // the full distribution while letting us pass the seed through.
                sampling = .random(probabilityThreshold: 1.0, seed: seed)
            } else {
                sampling = nil // framework default sampling
            }
            return GenerationOptions(
                sampling: sampling,
                temperature: temperature,
                maximumResponseTokens: req.maxNewTokens)
        }
    }
    #endif
}

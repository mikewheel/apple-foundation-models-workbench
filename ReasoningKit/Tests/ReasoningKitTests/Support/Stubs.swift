import Foundation
import ReasoningKit

/// A Track-A-shaped backend for pure-unit capability-gating tests (Ch05 test
/// 5): carries `.appleFM`'s honest capability set without ever touching the
/// FoundationModels framework, so the gate logic is testable anywhere.
struct TrackAStubGenerator: TextGenerator {
    let id: BackendID = .appleFM
    var capabilities: BackendCapabilities { BackendRegistry.capabilities(for: .appleFM) }

    func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        GenerationResult(
            text: "stub",
            tokenCount: nil,
            wallTime: 0.001,
            tokensPerSecond: nil,
            sampling: req.sampling,
            backend: id,
            finishReason: .endOfSequence)
    }

    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.token(id: nil, text: "stub"))
            continuation.finish()
        }
    }
}

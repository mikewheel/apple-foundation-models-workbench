import Foundation
import ReasoningKit

/// Scripted `TextGenerator` for pure-unit tests of vote / refinement /
/// harness logic. Thread-safe; records every request so tests can assert on
/// call counts and the seeds actually passed (e.g. self-consistency's
/// `base+i+1` rule, early-stop request counts).
final class MockTextGenerator: TextGenerator, @unchecked Sendable {
    let id: BackendID
    let capabilities: BackendCapabilities

    private let lock = NSLock()
    private var script: [String]
    private var cursor = 0
    private(set) var requests: [GenerationRequest] = []

    /// `script`: responses returned in order; when exhausted, the last entry
    /// repeats (so k-sample loops never underflow).
    init(
        script: [String],
        id: BackendID = .appleFM,
        capabilities: BackendCapabilities = [.sampledDecoding, .seededSampling]
    ) {
        precondition(!script.isEmpty, "MockTextGenerator needs at least one scripted response")
        self.script = script
        self.id = id
        self.capabilities = capabilities
    }

    var requestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return requests.count
    }

    var recordedRequests: [GenerationRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    private func nextResponse(for req: GenerationRequest) -> String {
        lock.lock(); defer { lock.unlock() }
        requests.append(req)
        let text = script[min(cursor, script.count - 1)]
        cursor += 1
        return text
    }

    func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        let text = nextResponse(for: req)
        return GenerationResult(
            text: text,
            tokenCount: nil,
            wallTime: 0.001,
            tokensPerSecond: nil,
            sampling: req.sampling,
            backend: id,
            finishReason: .endOfSequence)
    }

    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let text = self.nextResponse(for: req)
            continuation.yield(.delta(text))
            continuation.yield(.completed(GenerationResult(
                text: text,
                tokenCount: nil,
                wallTime: 0.001,
                tokensPerSecond: nil,
                sampling: req.sampling,
                backend: self.id,
                finishReason: .endOfSequence)))
            continuation.finish()
        }
    }
}

/// Scripted `AnswerScorer` (ch. 5 refinement/tiebreak tests): returns scores
/// in order, records what it scored.
final class MockScorer: AnswerScorer, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Double]
    private var cursor = 0
    private(set) var scored: [String] = []

    init(script: [Double]) {
        precondition(!script.isEmpty, "MockScorer needs at least one scripted score")
        self.script = script
    }

    var callCount: Int {
        lock.lock(); defer { lock.unlock() }
        return scored.count
    }

    func score(question: String, answer: String) async throws -> Double {
        lock.withLock {
            scored.append(answer)
            let value = script[min(cursor, script.count - 1)]
            cursor += 1
            return value
        }
    }
}

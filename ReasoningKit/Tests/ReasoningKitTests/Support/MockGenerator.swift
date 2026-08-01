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
            continuation.yield(.token(id: nil, text: text))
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

/// Trivial tokenizer for mocks: token IDs are Unicode scalar values.
struct MockTokenizer: ReasoningTokenizer {
    var vocabSize: Int
    var eosTokenID: Int

    init(vocabSize: Int = 1_000, eosTokenID: Int = 0) {
        self.vocabSize = vocabSize
        self.eosTokenID = eosTokenID
    }

    func encode(_ text: String) throws -> [Int] {
        text.unicodeScalars.map { Int($0.value) % vocabSize }
    }

    func decode(_ ids: [Int]) throws -> String {
        String(String.UnicodeScalarView(ids.compactMap { Unicode.Scalar(UInt32($0)) }))
    }
}

/// Scripted `TokenLevelModel` driving the decoding-loop unit tests (Ch02
/// tests 5–6: EOS stop, max-token cap) without any device or artifact.
///
/// `logitsScript[0]` is returned by `prefill`; `logitsScript[n]` by the n-th
/// `decodeStep`. When the script runs out, the last row repeats. Rows must
/// be `vocabSize` wide. To emit EOS at step k, give row k an argmax at
/// `tokenizer.eosTokenID`.
final class MockTokenLevelModel: TokenLevelModel, @unchecked Sendable {
    let id: BackendID = .coreAI_qwen3_0_6b_base
    let capabilities: BackendCapabilities = .full
    let tokenizer: any ReasoningTokenizer

    private let lock = NSLock()
    private let logitsScript: [[Double]]
    private var step = 0
    private(set) var prefillCalls: [[Int]] = []
    private(set) var decodeStepCalls: [Int] = []
    /// Scripted per-token logprobs for `answerTokenLogprobs`.
    var logprobScript: [Double]

    init(
        logitsScript: [[Double]],
        tokenizer: MockTokenizer = MockTokenizer(),
        logprobScript: [Double] = []
    ) {
        precondition(!logitsScript.isEmpty, "MockTokenLevelModel needs at least one logits row")
        self.logitsScript = logitsScript
        self.tokenizer = tokenizer
        self.logprobScript = logprobScript
    }

    /// Convenience: a model that keeps emitting `token` until emitting EOS at
    /// `eosAtStep` (0-based decode step; nil = never). Used by the EOS/cap
    /// loop tests.
    convenience init(
        vocabSize: Int = 16,
        emitting token: Int = 1,
        eosAtStep: Int?,
        eosTokenID: Int = 0,
        maxScriptLength: Int = 64
    ) {
        var rows: [[Double]] = []
        for step in 0..<maxScriptLength {
            var row = [Double](repeating: 0.0, count: vocabSize)
            if let eosAtStep, step >= eosAtStep {
                row[eosTokenID] = 10.0
            } else {
                row[token] = 10.0
            }
            rows.append(row)
        }
        self.init(
            logitsScript: rows,
            tokenizer: MockTokenizer(vocabSize: vocabSize, eosTokenID: eosTokenID))
    }

    private func nextLogits() -> Logits {
        lock.lock(); defer { lock.unlock() }
        let row = logitsScript[min(step, logitsScript.count - 1)]
        step += 1
        return Logits(row)
    }

    func prefill(_ tokens: [Int]) async throws -> Logits {
        lock.withLock { prefillCalls.append(tokens) }
        return nextLogits()
    }

    func decodeStep(_ token: Int) async throws -> Logits {
        lock.withLock { decodeStepCalls.append(token) }
        return nextLogits()
    }

    func resetState() async {
        lock.withLock { step = 0 }
    }

    func answerTokenLogprobs(prompt: [Int], answer: [Int]) async throws -> [Double] {
        lock.withLock { logprobScript }
    }

    func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        let prompt = try tokenizer.encode(req.prompt)
        let tokens = try await DecodingLoop.generate(
            model: self,
            prompt: prompt,
            maxNewTokens: req.maxNewTokens ?? 64,
            sampling: req.sampling)
        return GenerationResult(
            text: try tokenizer.decode(tokens),
            tokenCount: tokens.count,
            wallTime: 0.001,
            tokensPerSecond: nil,
            sampling: req.sampling,
            backend: id,
            finishReason: nil)
    }

    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ReasoningKitError.unimplemented("MockTokenLevelModel.stream"))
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

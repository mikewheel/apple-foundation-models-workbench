#if DEBUG
import Foundation
import ReasoningKit

/// A stand-in model for UI smoke tests.
///
/// The iOS simulator reports the on-device model as available but fails every
/// generation call immediately, so a simulator run finishes in seconds with
/// every row marked `.error` — which is correct behavior, but leaves the live
/// worksheet with nothing to show. This generator answers slowly and gets a
/// deterministic share of problems right, so the run screen can be exercised
/// on a machine without a working model. DEBUG-only, and only reachable via
/// the `REASONINGLAB_AUTOSTART=demo` launch hook.
struct DemoGenerator: TextGenerator {
    let id: BackendID = .appleFM
    var capabilities: BackendCapabilities { BackendRegistry.capabilities(for: .appleFM) }

    /// Ground truth by problem text, so the demo can produce a believable mix
    /// of right and wrong answers.
    let answersByProblem: [String: String]
    var perCallDelay: Duration = .milliseconds(600)
    /// Roughly what share of problems the baseline arm gets right.
    var baselineHitRate: Int = 55
    /// The enhanced arm does a bit better, so the score race has a story.
    var enhancedHitRate: Int = 75

    func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        try await Task.sleep(for: perCallDelay)

        let isEnhanced = req.prompt.contains("step") || !req.sampling.isGreedy
        let match = answersByProblem.first { req.prompt.contains($0.key) }
        let truth = match?.value ?? "42"
        let bucket = Int(Self.stableHash(match?.key ?? req.prompt) % 100)
        let correct = bucket < (isEnhanced ? enhancedHitRate : baselineHitRate)
        let answer = correct ? truth : "\(truth)7"

        let text = """
        Working through it: this is simulated output from the demo generator, \
        standing in for the on-device model so the run screen has something to \
        display. Consider the given quantities, apply the relevant identity, \
        and simplify.

        \\boxed{\(answer)}
        """
        return GenerationResult(
            text: text,
            tokenCount: nil,
            wallTime: Double(perCallDelay.components.seconds)
                + Double(perCallDelay.components.attoseconds) / 1e18,
            tokensPerSecond: nil,
            sampling: req.sampling,
            backend: id,
            finishReason: .endOfSequence)
    }

    /// Swift's String.hashValue is seeded per process launch, so it would make
    /// the "deterministic" demo differ on every run. FNV-1a is stable.
    private static func stableHash(_ s: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in s.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }

    func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let result = try await generate(req)
                continuation.yield(.delta(result.text))
                continuation.yield(.completed(result))
                continuation.finish()
            }
        }
    }
}
#endif

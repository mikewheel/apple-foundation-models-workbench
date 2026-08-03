import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 2 — Generating text with a pretrained LLM (book pp. 18–56).
///
/// This is the chapter that shrinks the most under this scope, and the shape
/// of what's left is itself the finding. The book spends chapter 2 building
/// the machinery *underneath* generation — tokenizer round-trips, the
/// autoregressive loop, EOS handling, KV caching, tokens/sec — and none of
/// that is addressable through Foundation Models: the loop, the cache, and the
/// tokenizer all live behind `respond(to:)`.
///
/// What remains testable is the observable surface: streaming arrives
/// incrementally, greedy is deterministic, the response cap truncates, and
/// timing is measurable while token counts are not. That last asymmetry is
/// why every later measurement in this project is in characters and seconds
/// rather than the book's tokens and tokens/sec.
@Suite("Chapter 2 — Generation through the Foundation Models API")
struct Ch02_GenerationTests {

    /// The book's §2.6 demo prompt, reused so run logs stay comparable.
    private static let samplePrompt = "Explain large language models."

    // MARK: - Streaming (book §2.7's streaming greedy generate)

    /// Plan Ch02 item 7. At least one `.delta` event must arrive before
    /// `.completed`, and concatenating the deltas must reconstruct the
    /// completed result's text exactly.
    ///
    /// The plan's original assertion — one event per generated token — is not
    /// checkable here: the framework streams cumulative snapshots at its own
    /// cadence and never names a token, so `.delta` count is a property of
    /// Apple's streaming granularity, not of the generation.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func streamYieldsIncrementally() async throws {
        let backend = AppleFMBackend()
        var events: [GenerationEvent] = []
        for try await event in backend.stream(GenerationRequest(
            prompt: Self.samplePrompt,
            sampling: .greedy,
            maxNewTokens: 64
        )) {
            events.append(event)
        }

        let completedIndex = try #require(
            events.firstIndex(where: { if case .completed = $0 { return true } else { return false } }),
            "stream must end with a .completed event")
        let deltaIndices = events.indices.filter {
            if case .delta = events[$0] { return true } else { return false }
        }
        let firstDeltaIndex = try #require(deltaIndices.first,
                                           "at least one .delta event must be yielded")
        #expect(firstDeltaIndex < completedIndex, "a .delta event must arrive before .completed")

        guard case .completed(let result) = events[completedIndex] else {
            Issue.record("completed index did not hold a .completed event")
            return
        }
        let joined = events.reduce(into: "") { text, event in
            if case .delta(let chunk) = event { text += chunk }
        }
        #expect(joined == result.text,
                "concatenated deltas must reconstruct the final text exactly")
    }

    // MARK: - Stats (book §2.7's stats helper, Listing 2.3)

    /// Plan Ch02 item 8, restated for a backend that hides its tokens. A
    /// 64-token-capped greedy run must report a positive `wallTime` and log
    /// via `RunLogger`; `tokenCount` and `tokensPerSecond` must be *nil*,
    /// because reporting an estimate as if it were measured is exactly the
    /// kind of quiet fiction this project refuses.
    ///
    /// NO absolute throughput thresholds — thermal variance makes them flaky.
    /// Comparing against the book's tables is analysis, not assertion.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func statsArePopulated() async throws {
        let backend = AppleFMBackend()
        let result = try await backend.generate(GenerationRequest(
            prompt: Self.samplePrompt,
            sampling: .greedy,
            maxNewTokens: 64))

        #expect(result.wallTime > 0, "wallTime must be measured and positive")
        #expect(!result.text.isEmpty, "a completed run must carry text")
        #expect(result.tokenCount == nil,
                "token counts are not observable through this API — nil is the honest value")
        #expect(result.tokensPerSecond == nil,
                "tokens/sec cannot be computed without a token count")
        #expect(result.sampling == .greedy, "the resolved sampling spec travels with the result")

        _ = try await RunLogger.shared.log(result: result, label: "ch02.stats")
    }

    // MARK: - Determinism and truncation

    /// Plan Ch02 item 10. Two calls with the same prompt under `.greedy` must
    /// return identical text — greedy decoding is deterministic even when the
    /// mechanism is Apple's. This is the property every later A/B comparison
    /// rests on: without it, a measured accuracy difference could just be
    /// sampling noise.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func fmGreedyIsDeterministic() async throws {
        let backend = AppleFMBackend()
        let request = GenerationRequest(prompt: "What is 2+2?", sampling: .greedy)
        let first = try await backend.generate(request)
        let second = try await backend.generate(request)
        #expect(first.text == second.text, "two greedy runs must produce identical text")
    }

    /// Plan Ch02 item 11: `maxNewTokens: 16` must yield a visibly truncated
    /// response. We assert a rough CHARACTER bound (< 200), not a token count
    /// — the cap is enforced in a unit we cannot observe.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func fmMaxTokensRespected() async throws {
        let backend = AppleFMBackend()
        let result = try await backend.generate(GenerationRequest(
            prompt: "Count upward from 1, listing each number on its own line, as far as you can.",
            sampling: .greedy,
            maxNewTokens: 16))
        #expect(result.text.count < 200,
                "16-token cap should visibly truncate the response; got \(result.text.count) characters")
    }

    /// Book exercise 2.2 asks what changes when the same greedy generation
    /// runs on different hardware. Rerun-to-rerun stability is the part we can
    /// observe: two independently constructed backends, same prompt, greedy,
    /// must agree. A failure here is a genuine finding (the system model was
    /// swapped or updated underneath the run), which is why it asserts rather
    /// than merely reporting.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func greedyIsStableAcrossBackendInstances() async throws {
        let request = GenerationRequest(
            prompt: PromptTemplates.mathBoxed(question: "What is $1+2+3$?"),
            sampling: .greedy,
            maxNewTokens: 128)
        let first = try await AppleFMBackend().generate(request)
        let second = try await AppleFMBackend().generate(request)
        #expect(first.text == second.text,
                "a fresh backend instance must not change greedy output")
    }
}

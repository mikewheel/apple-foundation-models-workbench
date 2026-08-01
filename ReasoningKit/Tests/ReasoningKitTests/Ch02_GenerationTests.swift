import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 2 — Generating text with a pretrained LLM (book pp. 18–56).
///
/// Covers: tokenizer round-trips and reference-ID parity (book §2.2–2.4,
/// exercise 2.1), the autoregressive greedy loop with EOS / max-token stopping
/// (book §2.6–2.7), streaming, the stats helper (book §2.7, Listing 2.3), KV-cache
/// correctness restated as prefill-equivalence for a stateful exported graph,
/// cold-vs-warm load as the `torch.compile` analog, Track-A determinism and
/// truncation behavior, and exercise 2.2's cross-device divergence probe.
/// Plan: REASONING_MODEL_TDD_PLAN.md, Chapter 2 (lines 172–201).
@Suite("Chapter 2 — Generating text with a pretrained LLM")
struct Ch02_GenerationTests {

    // MARK: - Helpers (nested to avoid cross-file collisions)

    /// Resolves the exported base artifact through `ModelStore` (so a missing
    /// bundle fails with the export hint) and loads the Track B backend.
    private static func loadBaseBackend() throws -> CoreAIBackend {
        let url = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        return try CoreAIBackend(bundleURL: url)
    }

    /// Builds the bundled Qwen tokenizer exactly as the fixture recipe
    /// specifies; the fallback path is intentionally non-existent so an
    /// unrecorded tokenizer fails loudly, naming the recording tool.
    private static func loadBaseTokenizer() throws -> QwenTokenizer {
        try QwenTokenizer(tokenizerJSON: Fixtures.url("tokenizer.json") ?? URL(fileURLWithPath: "/unrecorded—run-tools-record_fixtures.py/tokenizer.json"))
    }

    /// Exercise 2.2 helper: index of the first differing token, or nil when
    /// the sequences are fully equal (a length mismatch diverges at the
    /// shorter length).
    private static func firstDivergenceIndex(_ a: [Int], _ b: [Int]) -> Int? {
        for i in 0..<min(a.count, b.count) where a[i] != b[i] { return i }
        return a.count == b.count ? nil : min(a.count, b.count)
    }

    // MARK: - Tokenizer (book §2.2–2.4, exercise 2.1; plan Ch02 items 1–2)

    /// Plan Ch02 item 1 (book §2.2–2.4, exercise 2.1: invented words +
    /// non-Latin script live in the fixture set). For every base-variant case,
    /// `decode(encode(s)) == s`. Loading the fixture inside a `.unit` test is
    /// deliberate: while `tokenizer_cases.json` is unrecorded this fails red
    /// with a clear resourceMissing message.
    @Test(.tags(.unit))
    func tokenizerRoundTripIsExact() throws {
        let cases = try Fixtures.load([TokenizerCaseFixture].self, from: "tokenizer_cases.json")
        let tokenizer = try Self.loadBaseTokenizer()
        for testCase in cases where testCase.variant == "base" {
            let roundTrip = try tokenizer.decode(tokenizer.encode(testCase.text))
            #expect(roundTrip == testCase.text, "round-trip mismatch for case: \(testCase.text)")
        }
    }

    /// Plan Ch02 item 2 (book §2.2–2.4). `encode(s)` must equal the reference
    /// IDs recorded from the book's Qwen3Tokenizer, exactly, per case. This
    /// catches a wrong tokenizer file or a wrong special-token config — the
    /// silent failure modes the ch. 2 amendment warns about.
    @Test(
        .tags(.parity),
        .enabled(if: TestEnvironment.nonUnitEnabled, "Skipped under the UnitOnly plan."),
        .enabled(if: Fixtures.exists("tokenizer_cases.json"), Fixtures.skipMessage("tokenizer_cases.json"))
    )
    func tokenizerIDsMatchReference() throws {
        let cases = try Fixtures.load([TokenizerCaseFixture].self, from: "tokenizer_cases.json")
        let tokenizer = try Self.loadBaseTokenizer()
        for testCase in cases where testCase.variant == "base" {
            let ids = try tokenizer.encode(testCase.text)
            #expect(ids == testCase.ids, "token ID mismatch for case: \(testCase.text)")
        }
    }

    // MARK: - Greedy decode parity (book §2.6; plan Ch02 item 3)

    /// Plan Ch02 item 3 (book §2.6's autoregressive loop). 32 greedy tokens
    /// for the fixture prompt must equal `greedy_golden_qwen3base.json`
    /// exactly — zero tolerance by default. If ANE/GPU nondeterminism
    /// surfaces, the sanctioned relaxation is longest-common-prefix >= 24
    /// with the diverging tail logged — record that decision in
    /// DIVERGENCES.md FIRST. Goldens come from the same exported artifact on
    /// the Mac, never PyTorch bf16 (ch. 2 amendment).
    @Test(
        .tags(.device, .parity),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)),
        .enabled(if: Fixtures.exists("greedy_golden_qwen3base.json"), Fixtures.skipMessage("greedy_golden_qwen3base.json"))
    )
    func greedyDecodeMatchesMacGolden() async throws {
        let golden = try Fixtures.load(GreedyGoldenFixture.self, from: "greedy_golden_qwen3base.json")
        let backend = try Self.loadBaseBackend()
        let promptIDs = try backend.tokenizer.encode(golden.prompt)
        let tokens = try await DecodingLoop.generate(
            model: backend,
            prompt: promptIDs,
            maxNewTokens: 32,
            sampling: .greedy)
        #expect(tokens == golden.tokenIDs, "greedy decode diverged from Mac golden (zero tolerance; see doc comment for the sanctioned relaxation)")
    }

    // MARK: - KV-cache correctness (book §2.8; plan Ch02 item 4)

    /// Plan Ch02 item 4: the book's KV-cache-correctness claim (§2.8),
    /// restated for a stateful graph — the exported iOS graph *is* stateful,
    /// so cache correctness becomes prefill-equivalence: logits of
    /// `prefill(p + [t])` must match `prefill(p)` then `decodeStep(t)` to
    /// within max |Δ| < 1e-2 (stated start tolerance for quantized fp16
    /// graphs; tighten empirically).
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base))
    )
    func prefillEqualsPrefillPlusStep() async throws {
        let backend = try Self.loadBaseBackend()
        let tokenizer = backend.tokenizer
        let p = try tokenizer.encode("The capital of France is")
        let parisTokens = try tokenizer.encode(" Paris")
        let t = try #require(parisTokens.first, "encoding \" Paris\" must yield at least one token")

        let logitsA = try await backend.prefill(p + [t])
        await backend.resetState()
        _ = try await backend.prefill(p)
        let logitsB = try await backend.decodeStep(t)

        try #require(logitsA.count == logitsB.count, "logit widths differ: \(logitsA.count) vs \(logitsB.count)")
        var maxDiff = 0.0
        for (a, b) in zip(logitsA.values, logitsB.values) {
            maxDiff = max(maxDiff, abs(a - b))
        }
        #expect(maxDiff < 1e-2, "prefill(p+[t]) vs prefill(p)+decodeStep(t): max |Δ| = \(maxDiff), tolerance 1e-2")
    }

    // MARK: - Loop stopping rules (book §2.7; plan Ch02 items 5–6)

    /// Plan Ch02 item 5 (book §2.7's EOS stopping rule). A mock that favors
    /// token 1 on decode rows 0–4 and EOS (id 0) on row 5 must stop the loop
    /// at exactly 5 generated tokens — the EOS itself is never emitted.
    @Test(.tags(.unit))
    func eosStopsGeneration() async throws {
        let model = MockTokenLevelModel(vocabSize: 16, emitting: 1, eosAtStep: 5)
        let tokens = try await DecodingLoop.generate(
            model: model,
            prompt: [7, 8],
            maxNewTokens: 64,
            sampling: .greedy)
        #expect(tokens.count == 5, "loop must stop at EOS after 5 tokens, got \(tokens.count)")
        #expect(!tokens.contains(model.tokenizer.eosTokenID), "EOS token must not appear in the returned tokens")
    }

    /// Plan Ch02 item 6 (book §2.7's max-token stopping rule). A mock that
    /// never emits EOS must yield exactly the cap.
    @Test(.tags(.unit))
    func maxNewTokensRespected() async throws {
        let model = MockTokenLevelModel(vocabSize: 16, emitting: 1, eosAtStep: nil)
        let tokens = try await DecodingLoop.generate(
            model: model,
            prompt: [7, 8],
            maxNewTokens: 8,
            sampling: .greedy)
        #expect(tokens.count == 8, "loop must generate exactly maxNewTokens (8), got \(tokens.count)")
    }

    // MARK: - Streaming and stats (book §2.7; plan Ch02 items 7–8)

    /// Plan Ch02 item 7 (book §2.7's streaming greedy generate). At least one
    /// `.token` event must arrive before `.completed`, and the number of
    /// `.token` events must equal the completed result's `tokenCount`.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base))
    )
    func streamYieldsIncrementally() async throws {
        let backend = try Self.loadBaseBackend()
        let promptIDs = try backend.tokenizer.encode("Explain large language models.")

        var events: [GenerationEvent] = []
        for try await event in DecodingLoop.stream(
            model: backend,
            prompt: promptIDs,
            maxNewTokens: 16,
            sampling: .greedy
        ) {
            events.append(event)
        }

        let tokenIndices = events.indices.filter {
            if case .token = events[$0] { return true } else { return false }
        }
        let completedIndex = try #require(
            events.firstIndex(where: { if case .completed = $0 { return true } else { return false } }),
            "stream must end with a .completed event")
        let firstTokenIndex = try #require(tokenIndices.first, "at least one .token event must be yielded")
        #expect(firstTokenIndex < completedIndex, "a .token event must arrive before .completed")

        guard case .completed(let result) = events[completedIndex] else {
            Issue.record("completed index did not hold a .completed event")
            return
        }
        #expect(tokenIndices.count == result.tokenCount, ".token event count (\(tokenIndices.count)) must equal the completed result's tokenCount (\(String(describing: result.tokenCount)))")
    }

    /// Plan Ch02 item 8 (book §2.7's stats helper, Listing 2.3). A 64-token greedy run
    /// must report `tokensPerSecond > 0` and `wallTime > 0`, then log via
    /// `RunLogger`. NO absolute throughput thresholds — thermal variance
    /// makes them flaky; the phone-vs-Mac-vs-book-table comparison is
    /// analysis, not assertion.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base))
    )
    func statsArePopulated() async throws {
        let backend = try Self.loadBaseBackend()
        let result = try await backend.generate(GenerationRequest(
            prompt: "Explain large language models.",
            sampling: .greedy,
            maxNewTokens: 64))
        let tokensPerSecond = try #require(result.tokensPerSecond, "Track B must report tokensPerSecond")
        #expect(tokensPerSecond > 0, "tokensPerSecond must be positive")
        #expect(result.wallTime > 0, "wallTime must be positive")
        _ = try await RunLogger.shared.log(result: result, label: "ch02.stats")
    }

    // MARK: - Cold vs warm load (book §2.9 torch.compile analog; plan Ch02 item 9)

    /// Plan Ch02 item 9: `torch.compile` (book §2.9) maps to Core AI
    /// ahead-of-time compilation / on-device specialization, so the analog
    /// experiment is cold-load vs warm-load time in-process. Informational —
    /// equality is allowed.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base))
    )
    func warmLoadNotSlowerThanCold() throws {
        let url = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let clock = ContinuousClock()
        let cold = try clock.measure {
            _ = try CoreAIBackend(bundleURL: url)
        }
        let warm = try clock.measure {
            _ = try CoreAIBackend(bundleURL: url)
        }
        #expect(warm <= cold, "warm load (\(warm)) should not be slower than cold load (\(cold)) — specialization cache")
    }

    // MARK: - Track A behavior (plan Ch02 items 10–11)

    /// Plan Ch02 item 10: two Track-A calls with the same prompt under
    /// `.greedy` must return identical text — greedy decoding is
    /// deterministic even when the mechanism is Apple's.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func fmGreedyIsDeterministic() async throws {
        let backend = AppleFMBackend()
        let request = GenerationRequest(prompt: "What is 2+2?", sampling: .greedy)
        let first = try await backend.generate(request)
        let second = try await backend.generate(request)
        #expect(first.text == second.text, "two greedy Track-A runs must produce identical text")
    }

    /// Plan Ch02 item 11: `maxNewTokens: 16` must yield a visibly truncated
    /// response. Track A hides tokens, so we assert a rough CHARACTER bound
    /// (< 200), not a token count — that asymmetry between tracks is
    /// reported, not papered over.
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
        #expect(result.text.count < 200, "16-token cap should visibly truncate the response; got \(result.text.count) characters")
    }

    // MARK: - Exercise 2.2 (plan Ch02 exercises)

    /// Exercise 2.2 → cross-device greedy comparison: decode 32 greedy tokens
    /// on this hardware and report the first divergence index against the Mac
    /// golden (nil if fully equal — good). No equality assertion here: this
    /// is the on-device version of the book's CPU/CUDA/MPS nondeterminism
    /// note, and the observed divergence behavior feeds the essay write-up.
    @Test(
        .tags(.heavy, .parity),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)),
        .enabled(if: Fixtures.exists("greedy_golden_qwen3base.json"), Fixtures.skipMessage("greedy_golden_qwen3base.json"))
    )
    func crossDeviceGreedyComparison() async throws {
        let golden = try Fixtures.load(GreedyGoldenFixture.self, from: "greedy_golden_qwen3base.json")
        let backend = try Self.loadBaseBackend()
        let promptIDs = try backend.tokenizer.encode(golden.prompt)

        let start = Date()
        let deviceTokens = try await DecodingLoop.generate(
            model: backend,
            prompt: promptIDs,
            maxNewTokens: 32,
            sampling: .greedy)
        let wallTime = Date().timeIntervalSince(start)

        let divergence = Self.firstDivergenceIndex(deviceTokens, golden.tokenIDs)
        let divergenceDescription = divergence.map(String.init) ?? "nil (fully equal — good)"

        _ = try await RunLogger.shared.log(RunLogEntry(
            label: "ch02.crossDeviceGreedyComparison",
            backend: .coreAI_qwen3_0_6b_base,
            timestamp: Date(),
            text: "first divergence index vs Mac golden: \(divergenceDescription)",
            tokenCount: deviceTokens.count,
            wallTime: wallTime,
            tokensPerSecond: nil,
            sampling: .greedy))

        #expect(!deviceTokens.isEmpty, "Exercise 2.2 comparison completed; first divergence index vs Mac golden: \(divergenceDescription)")
    }
}

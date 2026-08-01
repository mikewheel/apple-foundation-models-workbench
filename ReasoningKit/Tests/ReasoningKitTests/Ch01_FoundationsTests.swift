import Foundation
import Testing
@testable import ReasoningKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Chapter 1 — Understanding reasoning models (book pp. 1–17).
///
/// The book's chapter 1 is conceptual (reasoning = intermediate steps before
/// the final answer; the three improvement families). Per the plan amendment
/// (REASONING_MODEL_TDD_PLAN.md §4, Chapter 1), it becomes *environment
/// bring-up* here: prove both tracks exist, load, and answer, and encode the
/// black-box vs. open-weights split as an executable capability registry.
@Suite("Chapter 1 — Foundations: two tracks, honest capabilities")
struct Ch01_FoundationsTests {

    /// True iff `status` is the `.other(_)` catch-all case.
    private static func isOther(_ status: BackendStatus) -> Bool {
        if case .other = status { return true }
        return false
    }

    /// Plan Ch01 test 1: `AppleFMBackend.status` maps
    /// `SystemLanguageModel.default.availability` into our `BackendStatus`
    /// enum (available / deviceNotEligible / notEnabled / modelNotReady /
    /// other). Meaningful even when the model isn't ready, so gated on
    /// framework presence rather than `appleFMUsable`. AppleFMBackend is
    /// implemented — this may run green on a capable Mac (M0: "Ch01 green").
    @Test(
        .tags(.device),
        .enabled(
            if: TestEnvironment.nonUnitEnabled && AppleFMBackend.isRuntimeAvailable,
            "FoundationModels framework absent on this platform.")
    )
    func fmAvailabilityIsSurfaced() throws {
        #if canImport(FoundationModels)
        let status = AppleFMBackend().status
        switch SystemLanguageModel.default.availability {
        case .available:
            #expect(status == .available, "FM .available must surface as BackendStatus.available")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                #expect(status == .deviceNotEligible,
                        "FM .unavailable(.deviceNotEligible) must surface as .deviceNotEligible")
            case .appleIntelligenceNotEnabled:
                #expect(status == .notEnabled,
                        "FM .unavailable(.appleIntelligenceNotEnabled) must surface as .notEnabled")
            case .modelNotReady:
                #expect(status == .modelNotReady,
                        "FM .unavailable(.modelNotReady) must surface as .modelNotReady")
            @unknown default:
                #expect(Self.isOther(status),
                        "Unknown FM unavailable reason must surface as .other")
            }
        @unknown default:
            #expect(Self.isOther(status),
                    "Unknown FM availability case must surface as .other")
        }
        #endif
    }

    /// Plan Ch01 test 2: greedy single-turn call returns non-empty text with
    /// a positive wall time. Port of the existing PocketLLM single-turn demo
    /// — the first test to go green.
    @Test(
        .tags(.device),
        .enabled(if: TestEnvironment.appleFMUsable,
                 Comment(rawValue: TestEnvironment.appleFMSkipMessage))
    )
    func fmSingleTurnReturnsNonEmpty() async throws {
        let backend = AppleFMBackend()
        let result = try await backend.generate(
            GenerationRequest(prompt: "What is 2+2?", sampling: .greedy))
        #expect(!result.text.isEmpty, "greedy single-turn answer must be non-empty")
        #expect(result.wallTime > 0, "wallTime must be measured (> 0)")
    }

    /// Plan Ch01 test 3: the exported Qwen3-0.6B base artifact resolves
    /// through `ModelStore` and `CoreAIBackend(bundleURL:)` loads it without
    /// throwing. Skips cleanly until the Mac export has been run; red (stub
    /// throws `.unimplemented`) once the artifact exists and until the loader
    /// is written.
    @Test(
        .tags(.device),
        .enabled(
            if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
            TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base))
    )
    func coreAIArtifactResolvesAndLoads() throws {
        let url = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        #expect(FileManager.default.fileExists(atPath: url.path),
                "resolved artifact URL must exist on disk")
        _ = try CoreAIBackend(bundleURL: url)
    }

    /// Plan Ch01 test 4: `prefill(encode("Explain large language models."))`
    /// returns logits with `count == vocabSize` from bundle metadata, and
    /// argmax is a valid token ID. This is the book's §2.6 "one forward pass,
    /// take the last row, argmax" moment, on the phone.
    @Test(
        .tags(.device),
        .enabled(
            if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base),
            TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base))
    )
    func coreAIGeneratesOneGreedyToken() async throws {
        let url = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let backend = try CoreAIBackend(bundleURL: url)
        let ids = try backend.tokenizer.encode("Explain large language models.")
        let logits = try await backend.prefill(ids)
        #expect(logits.count == backend.metadata.vocabSize,
                "prefill must return one score per vocab entry (bundle metadata vocabSize)")
        #expect((0..<backend.metadata.vocabSize).contains(logits.argmax()),
                "argmax of last-position logits must be a valid token ID")
    }

    /// Plan Ch01 test 5: `BackendRegistry.all` declares Track A (.appleFM)
    /// with sampling knobs but *without* `.logits/.logprobScoring/
    /// .tokenAccess/.swappableWeights`, and every Core AI backend with all
    /// six (`.full`). This test pins the architecture; if Apple later exposes
    /// logprobs in FM, changing this test is a deliberate act.
    @Test(.tags(.unit))
    func registryDeclaresHonestCapabilities() throws {
        let fm = try #require(BackendRegistry.all[.appleFM],
                              "registry must declare .appleFM")
        #expect(fm.contains(.sampledDecoding), ".appleFM has sampling knobs")
        #expect(fm.contains(.seededSampling), ".appleFM has seeded sampling")
        #expect(!fm.contains(.logits), ".appleFM must never claim raw logits")
        #expect(!fm.contains(.logprobScoring), ".appleFM must never claim logprob scoring")
        #expect(!fm.contains(.tokenAccess), ".appleFM must never claim token access")
        #expect(!fm.contains(.swappableWeights), ".appleFM must never claim swappable weights")

        for id in BackendID.allCases.filter({ $0 != .appleFM }) {
            let caps = try #require(BackendRegistry.all[id],
                                    "registry must declare \(id.rawValue)")
            #expect(caps == .full,
                    "\(id.rawValue) is Track B and must declare all six capabilities (.full)")
        }
    }
}

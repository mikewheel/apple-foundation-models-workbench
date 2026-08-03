import Foundation
import Testing
@testable import ReasoningKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Chapter 1 — Understanding reasoning models (book pp. 1–17).
///
/// The book's chapter 1 is conceptual (reasoning = intermediate steps before
/// the final answer; the three improvement families). Per the project plan's
/// chapter-1 amendment (the retired planning doc; see docs/divergences.md for how
/// to retrieve it), it becomes *environment bring-up* here: prove the model exists, is reachable, and answers — and
/// encode what it will and will not expose as an executable capability
/// registry, so later chapters fail loudly rather than quietly substituting
/// something weaker.
@Suite("Chapter 1 — Foundations: reaching the model, honest capabilities")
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

    /// Plan Ch01 test 5: `BackendRegistry.all` declares `.appleFM` with the
    /// sampling knobs `GenerationOptions` really offers and *without*
    /// `.logits/.logprobScoring/.tokenAccess/.swappableWeights`.
    ///
    /// This is the pin that defines the project's scope: those four absent
    /// capabilities are exactly the ones the book's chapters 4–8 need. If
    /// Apple later exposes any of them, changing this test is a deliberate
    /// act — and the signal that more of the book just became reachable.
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

        // Every declared backend must appear in the table: an unregistered
        // backend silently reports "no capabilities", which would make the
        // negative assertions above vacuously true for it.
        for id in BackendID.allCases {
            #expect(BackendRegistry.all[id] != nil, "registry must declare \(id.rawValue)")
        }
    }
}

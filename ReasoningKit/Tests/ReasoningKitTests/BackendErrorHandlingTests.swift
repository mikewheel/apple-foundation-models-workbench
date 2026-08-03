import Foundation
import Testing
@testable import ReasoningKit

/// Backend failure handling. A batch of hundreds of unattended calls fails in
/// more than one way, and the ways are not interchangeable: a guardrail hit is
/// the model's answer, a rate limit is the system throttling us, and a context
/// overflow is the *harness* misconfigured. Flattening all three into one
/// anonymous `.error` row is how an experiment gets silently corrupted, so
/// these tests pin the distinctions end to end.
///
/// No device needed — the throttling and overflow paths are driven through a
/// generator that throws them, and the backoff arithmetic is a pure function.
@Suite("Backend error handling — rate limits, context overflow, refusals")
struct BackendErrorHandlingTests {

    /// Fails every call with one scripted error.
    private struct AlwaysFails: TextGenerator {
        let id: BackendID = .appleFM
        let capabilities: BackendCapabilities = [.sampledDecoding, .seededSampling]
        let error: any Error

        func generate(_ req: GenerationRequest) async throws -> GenerationResult { throw error }
        func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
            AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }

    private static func problem(_ id: String = "p1", answer: String = "2") -> MathProblem {
        MathProblem(
            problem: "What is $1+1$?",
            answer: answer,
            solution: "Add.",
            level: 1,
            subject: "arith",
            uniqueID: id)
    }

    /// One problem through both arms, every call failing with `error`.
    private static func runFailing(_ error: any Error) async throws -> ComparisonRow {
        let engine = ComparisonEngine(generator: AlwaysFails(error: error))
        let config = TechniqueConfig(
            cotEnabled: false,
            selfConsistencyEnabled: false,
            bestOfNEnabled: false,
            refinementEnabled: false)
        var finished: ComparisonRun?
        for try await event in engine.run(problems: [problem()], dataset: "test", config: config) {
            if case .finished(let run) = event { finished = run }
        }
        let run = try #require(finished, "run must end with a .finished event")
        #expect(!run.interrupted, "a per-arm failure must not end the run")
        return try #require(run.rows.first)
    }

    // MARK: - Backoff arithmetic

    /// With no reset hint the wait doubles from `baseDelay` and stops at
    /// `maxDelay` — the framework gives no hint at all on the 26 API.
    @Test(.tags(.unit))
    func backoffDoublesFromTheBaseDelayWithoutAResetHint() {
        let policy = AppleFMBackend.RetryPolicy(maxRetries: 3, baseDelay: 2, maxDelay: 60)
        #expect(AppleFMBackend.retryDelay(retry: 1, resetDate: nil, policy: policy) == .seconds(2))
        #expect(AppleFMBackend.retryDelay(retry: 2, resetDate: nil, policy: policy) == .seconds(4))
        #expect(AppleFMBackend.retryDelay(retry: 3, resetDate: nil, policy: policy) == .seconds(8))

        // Doubling never escapes the ceiling: 30 → 60 → (120 clamped to) 60.
        let steep = AppleFMBackend.RetryPolicy(maxRetries: 3, baseDelay: 30, maxDelay: 60)
        #expect(AppleFMBackend.retryDelay(retry: 3, resetDate: nil, policy: steep) == .seconds(60))
    }

    /// A `resetDate` is the framework telling us when the window reopens, so
    /// it wins over the schedule — but it is still clamped, and a hint that
    /// has already passed means "go now", never a negative wait.
    @Test(.tags(.unit))
    func resetHintDrivesTheWaitButIsClampedAndNeverNegative() {
        let policy = AppleFMBackend.RetryPolicy(maxRetries: 3, baseDelay: 2, maxDelay: 60)
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

        #expect(AppleFMBackend.retryDelay(
            retry: 1, resetDate: now.addingTimeInterval(5), policy: policy, now: now) == .seconds(5))

        // An hour-away hint would park the whole batch; the ceiling holds.
        #expect(AppleFMBackend.retryDelay(
            retry: 1, resetDate: now.addingTimeInterval(3600), policy: policy, now: now) == .seconds(60))

        // Stale hint (the wait already elapsed while other work ran).
        let stale = AppleFMBackend.retryDelay(
            retry: 2, resetDate: now.addingTimeInterval(-30), policy: policy, now: now)
        #expect(stale == .zero, "a past resetDate must not produce a negative sleep")
        #expect(stale >= .zero)
    }

    /// Existing call sites construct the backend with no arguments; the retry
    /// policy must stay a default, not a required parameter.
    @Test(.tags(.unit))
    func defaultBackendKeepsItsNoArgumentInitAndABoundedPolicy() {
        let backend = AppleFMBackend()
        #expect(backend.retryPolicy == AppleFMBackend.RetryPolicy())
        #expect(backend.retryPolicy.maxRetries > 0, "retries must be bounded but non-zero")
        #expect(backend.retryPolicy.maxDelay <= 60, "no single wait may stall an unattended batch")
    }

    // MARK: - How failures land in a run

    /// A rate limit that outlasted the backend's retries is a throttling
    /// finding, not a wrong answer and not an anonymous error: the row must
    /// say so where someone reading a spoiled batch will see it.
    @Test(.tags(.unit))
    func exhaustedRateLimitReadsAsThrottlingInTheRow() async throws {
        let row = try await Self.runFailing(ReasoningKitError.rateLimited(resetDate: nil))

        #expect(row.baseline.verdict == .error)
        #expect(row.enhanced.verdict == .error)
        #expect(row.baselineText.contains("rate limited"),
                "the row text names the throttling, not a generic failure")
        #expect(row.enhancedTrace.contains { $0.contains("rate limited") && $0.contains("retries exhausted") })
    }

    /// The reset hint survives into the trace when the framework gave one —
    /// it is the only clue about how long the throttle lasted.
    @Test(.tags(.unit))
    func rateLimitTraceCarriesTheResetHintWhenPresent() async throws {
        let reset = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let row = try await Self.runFailing(ReasoningKitError.rateLimited(resetDate: reset))
        #expect(row.enhancedTrace.contains { $0.contains("limit resets") })
    }

    /// Context overflow is a configuration problem — response cap plus prompt
    /// against a 4,096-token window — so the row must not read as the model
    /// failing. Verdict stays `.error` (persisted reports decode four cases);
    /// the diagnosis lives in the text and trace.
    @Test(.tags(.unit))
    func contextOverflowReadsAsAConfigurationProblem() async throws {
        let row = try await Self.runFailing(ReasoningKitError.contextOverflow(
            "5000 tokens against a 4096-token window — lower maxNewTokens or shorten the prompt"))

        #expect(row.baseline.verdict == .error)
        #expect(row.baselineText.contains("context overflow"))
        let note = try #require(row.enhancedTrace.first)
        #expect(note.contains("context window exceeded"))
        #expect(note.contains("lower maxNewTokens"), "the trace keeps the actionable detail")
        #expect(row.baseline.extractedAnswer.isEmpty, "nothing was generated to extract")
    }

    /// Regression guard on the rewritten mapping: a refusal is still its own
    /// verdict category, never folded into "wrong" (plan §6.5).
    @Test(.tags(.unit))
    func refusalStillGetsItsOwnVerdict() async throws {
        let row = try await Self.runFailing(ReasoningKitError.refused("guardrail"))
        #expect(row.baseline.verdict == .refused)
        #expect(row.enhanced.verdict == .refused)
        #expect(row.baselineText == "(the model declined to answer)")
        #expect(row.enhancedTrace.contains("model refused"))
    }

    /// Anything the backend has no category for still lands as a plain
    /// `.error` carrying its own description — untranslated, not swallowed.
    @Test(.tags(.unit))
    func uncategorizedErrorsStayGeneric() async throws {
        struct Unmapped: Error {}
        let row = try await Self.runFailing(Unmapped())
        #expect(row.baseline.verdict == .error)
        #expect(row.baselineText.hasPrefix("(error: "))
        #expect(!row.baselineText.contains("rate limited"))
        #expect(!row.baselineText.contains("context overflow"))
    }
}

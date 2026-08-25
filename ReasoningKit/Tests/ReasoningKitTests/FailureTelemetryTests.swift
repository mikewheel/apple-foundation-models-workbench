import Foundation
import Testing
@testable import ReasoningKit

/// Failure telemetry. The motivating case is real: a MATH-500 run on iOS 27
/// started producing `com.apple.SensitiveContentAnalysisML error 15` on a set
/// of problems that contains nothing but high-school and undergraduate maths.
/// Two things were wrong with how that landed. It was anonymous — the row said
/// "The operation couldn't be completed" and nothing else — and it was
/// terminal, when the failure is a safety classifier that failed to *run* and
/// is therefore worth retrying.
///
/// These tests pin the whole path: recognising the failure, keeping its
/// detail, retrying it, and counting what happened.
///
/// No device needed — every failure is injected through a generator that
/// throws it, and the classification is pure `NSError` inspection.
@Suite("Failure telemetry — classification, capture, retry, aggregation")
struct FailureTelemetryTests {

    /// Counts attempts and fails the first `failures` of them. An actor
    /// because the retry loop is async and the count is read after it.
    private actor AttemptCounter {
        private var remaining: Int
        private(set) var attempts = 0
        init(failures: Int) { self.remaining = failures }

        func next() -> Bool {
            attempts += 1
            if remaining > 0 { remaining -= 1; return true }
            return false
        }
    }

    /// No waiting: the backoff arithmetic has its own tests, and a suite that
    /// actually slept through three doublings would take 14 seconds.
    private static let instantPolicy = AppleFMBackend.RetryPolicy(
        maxRetries: 3, baseDelay: 0, maxDelay: 0)

    private static let guardrailError = ReasoningKitError.guardrailUnavailable(
        domain: "com.apple.SensitiveContentAnalysisML", code: 15, detail: "classifier failed")

    private static func succeed() -> GenerationResult {
        GenerationResult(
            text: "\\boxed{2}", tokenCount: nil, wallTime: 0.001, tokensPerSecond: nil,
            sampling: .greedy, backend: .appleFM, finishReason: .endOfSequence)
    }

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
            problem: "What is $1+1$?", answer: answer, solution: "Add.",
            level: 1, subject: "arith", uniqueID: id)
    }

    private static let plainConfig = TechniqueConfig(
        cotEnabled: false, selfConsistencyEnabled: false,
        bestOfNEnabled: false, refinementEnabled: false)

    /// The failure exactly as the framework hands it over: an `NSError` in the
    /// safety classifier's own domain, with no localized description of any
    /// kind — which is why it renders as "The operation couldn't be completed."
    private static func sensitiveContentError(code: Int = 15) -> NSError {
        NSError(domain: "com.apple.SensitiveContentAnalysisML", code: code)
    }

    private static func run(
        _ generator: any TextGenerator,
        telemetry: FailureLog? = nil,
        config: TechniqueConfig = plainConfig
    ) async throws -> ComparisonRun {
        let engine = ComparisonEngine(generator: generator, telemetry: telemetry)
        var finished: ComparisonRun?
        for try await event in engine.run(
            problems: [problem()], dataset: "test", config: config
        ) {
            if case .finished(let run) = event { finished = run }
        }
        return try #require(finished, "run must end with a .finished event")
    }

    // MARK: - Recognising the guardrail subsystem

    /// The whole point: a safety classifier that failed to run is not the
    /// model refusing. Reading it as a refusal would turn an infrastructure
    /// fault into a claim that a maths question was unsafe.
    @Test(.tags(.unit))
    func safetyClassifierFailureIsItsOwnCategoryAndNotARefusal() {
        let mapped = AppleFMBackend.guardrailSubsystemFailure(Self.sensitiveContentError())
        let error = try! #require(mapped)
        guard case .guardrailUnavailable(let domain, let code, _) = error else {
            Issue.record("expected .guardrailUnavailable, got \(error)")
            return
        }
        #expect(domain == "com.apple.SensitiveContentAnalysisML")
        #expect(code == 15)

        let failure = RunFailure.capture(error)
        #expect(failure.category == .guardrailUnavailable)
        #expect(failure.category != .refused)
    }

    /// It does not always arrive at the top level. A capture that looked only
    /// at the outermost error would file a wrapped one as `.unknown`.
    @Test(.tags(.unit))
    func guardrailFailureIsFoundWhenWrappedByAnotherError() {
        let wrapped = NSError(
            domain: "com.apple.FoundationModels", code: 2,
            userInfo: [NSUnderlyingErrorKey: Self.sensitiveContentError()])

        let mapped = try! #require(AppleFMBackend.guardrailSubsystemFailure(wrapped))
        guard case .guardrailUnavailable(_, let code, _) = mapped else {
            Issue.record("expected .guardrailUnavailable, got \(mapped)")
            return
        }
        #expect(code == 15)
        #expect(RunFailure.capture(wrapped).category == .guardrailUnavailable)
    }

    /// Nothing else may be swept into the category — a sibling framework with
    /// a similar name is not the guardrail.
    @Test(.tags(.unit))
    func unrelatedErrorsAreNotClassifiedAsGuardrailFailures() {
        let unrelated = NSError(domain: "com.example.Something", code: 15)
        #expect(AppleFMBackend.guardrailSubsystemFailure(unrelated) == nil)
        #expect(RunFailure.capture(unrelated).category == .unknown)
    }

    // MARK: - What the record keeps

    /// The detail that makes a spoiled batch diagnosable rather than merely
    /// countable: the real domain and code, and the chain they came from.
    @Test(.tags(.unit))
    func captureKeepsTheDomainCodeAndUnderlyingChain() {
        let wrapped = NSError(
            domain: "com.apple.FoundationModels", code: 2,
            userInfo: [
                NSUnderlyingErrorKey: Self.sensitiveContentError(code: 15),
                NSLocalizedDescriptionKey: "generation failed",
            ])
        let failure = RunFailure.capture(wrapped, arm: .baseline, uniqueID: "p1")

        #expect(failure.domain == "com.apple.FoundationModels")
        #expect(failure.code == 2)
        #expect(failure.arm == .baseline)
        #expect(failure.uniqueID == "p1")
        #expect(failure.underlying.contains {
            $0.domain == "com.apple.SensitiveContentAnalysisML" && $0.code == 15
        })
        // The tally key must name the cause, not the wrapper — every distinct
        // guardrail fault would otherwise collapse onto one line.
        #expect(failure.causeSignature == "com.apple.SensitiveContentAnalysisML#15")
    }

    /// A cyclic chain must not hang the capture.
    @Test(.tags(.unit))
    func chainWalkTerminatesOnACycle() {
        let a = NSError(domain: "A", code: 1)
        let b = NSError(domain: "B", code: 2, userInfo: [NSUnderlyingErrorKey: a])
        // Not a true cycle (NSError is immutable) but deeply nested; the depth
        // cap is what is under test.
        var deep: NSError = b
        for i in 0..<50 {
            deep = NSError(domain: "D\(i)", code: i, userInfo: [NSUnderlyingErrorKey: deep])
        }
        let chain = RunFailure.chain(of: deep)
        #expect(chain.count < 20, "the walk must be depth-capped")
    }

    // MARK: - Retrying

    /// Transience is the actionable half of the diagnosis. A classifier that
    /// broke on one call has no reason to break on the next.
    @Test(.tags(.unit))
    func guardrailAndTimeoutAreTransientButRefusalAndOverflowAreNot() {
        #expect(ReasoningKitError.guardrailUnavailable(domain: "d", code: 1, detail: "x").isTransient)
        #expect(ReasoningKitError.timedOut("x").isTransient)
        #expect(ReasoningKitError.rateLimited(resetDate: nil).isTransient)
        #expect(!ReasoningKitError.refused("x").isTransient)
        #expect(!ReasoningKitError.contextOverflow("x").isTransient)
        #expect(FailureCategory.guardrailUnavailable.isTransient)
        #expect(!FailureCategory.refused.isTransient)
    }

    /// The fix for the motivating failure: a safety check that broke on one
    /// call is retried, and the call succeeds. Before this, the whole problem
    /// was lost to a fault that had nothing to do with the problem.
    @Test(.tags(.unit))
    func aTransientGuardrailFailureIsRetriedUntilItSucceeds() async throws {
        let counter = AttemptCounter(failures: 2)
        let log = FailureLog()
        await log.begin(uniqueID: "p1", arm: .baseline)

        let result = try await AppleFMBackend.withTransientRetries(
            policy: Self.instantPolicy, telemetry: log
        ) {
            if await counter.next() { throw Self.guardrailError }
            return Self.succeed()
        }

        #expect(result.text == "\\boxed{2}")
        #expect(await counter.attempts == 3, "two failures, then the success")
    }

    /// A recovered failure is invisible everywhere else: the row is fine, the
    /// score is fine. Recording it is the only way a run can show that the
    /// device is struggling before the scores start moving.
    @Test(.tags(.unit))
    func aRecoveredFailureIsRecordedEvenThoughTheCallSucceeds() async throws {
        let counter = AttemptCounter(failures: 2)
        let log = FailureLog()
        await log.begin(uniqueID: "p1", arm: .baseline)

        _ = try await AppleFMBackend.withTransientRetries(
            policy: Self.instantPolicy, telemetry: log
        ) {
            if await counter.next() { throw Self.guardrailError }
            return Self.succeed()
        }

        let recovered = await log.recovered()
        #expect(recovered.count == 1, "one record per call, not one per attempt")
        let record = try #require(recovered.first)
        #expect(record.recovered)
        #expect(record.category == .guardrailUnavailable)
        #expect(record.attempts == 3, "the record knows how hard the call fought")
        #expect(record.arm == .baseline, "context is stamped by the log")
        #expect(record.uniqueID == "p1")
    }

    /// Retries are bounded. When they run out the failure is terminal, marked
    /// as such, and carries the attempt count.
    @Test(.tags(.unit))
    func exhaustedRetriesProduceOneTerminalRecordCarryingTheAttemptCount() async throws {
        let counter = AttemptCounter(failures: .max)
        let log = FailureLog()
        await log.begin(uniqueID: "p1", arm: .enhanced)

        await #expect(throws: ReasoningKitError.self) {
            _ = try await AppleFMBackend.withTransientRetries(
                policy: Self.instantPolicy, telemetry: log
            ) {
                if await counter.next() { throw Self.guardrailError }
                return Self.succeed()
            }
        }

        #expect(await counter.attempts == 4, "the initial attempt plus maxRetries")
        let pending = await log.drainPending()
        #expect(pending.count == 1)
        #expect(pending.first?.recovered == false)
        #expect(pending.first?.attempts == 4)
        #expect(await log.recovered().isEmpty, "nothing recovered — it never succeeded")
    }

    /// A throttle and an internal fault are asking for different things. The
    /// throttle wants us to wait; the fault just needs another go. Backing
    /// both off on the same schedule would add hours to a 500-problem run.
    @Test(.tags(.unit))
    func aFaultBacksOffFasterThanAThrottle() {
        let policy = AppleFMBackend.RetryPolicy(
            maxRetries: 3, baseDelay: 2, maxDelay: 60, faultBaseDelay: 0.5)

        let throttle = AppleFMBackend.retryDelay(
            retry: 1, for: ReasoningKitError.rateLimited(resetDate: nil), policy: policy)
        let fault = AppleFMBackend.retryDelay(
            retry: 1, for: Self.guardrailError, policy: policy)
        #expect(throttle == .seconds(2))
        #expect(fault == .milliseconds(500))
        #expect(fault < throttle)

        // Still doubles, and still clamped.
        #expect(AppleFMBackend.retryDelay(retry: 3, for: Self.guardrailError, policy: policy)
                == .seconds(2))
        let steep = AppleFMBackend.RetryPolicy(
            maxRetries: 9, baseDelay: 2, maxDelay: 3, faultBaseDelay: 1)
        #expect(AppleFMBackend.retryDelay(retry: 8, for: Self.guardrailError, policy: steep)
                == .seconds(3))
    }

    /// A rate limit's reset hint still wins on the throttling path — the
    /// per-category split must not have quietly bypassed it.
    @Test(.tags(.unit))
    func theResetHintStillDrivesTheThrottlingPath() {
        let policy = AppleFMBackend.RetryPolicy(maxRetries: 3, baseDelay: 2, maxDelay: 60)
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let delay = AppleFMBackend.retryDelay(
            retry: 1,
            for: ReasoningKitError.rateLimited(resetDate: now.addingTimeInterval(5)),
            policy: policy, now: now)
        #expect(delay == .seconds(5))
    }

    /// The shape that spoiled the reported run: a burst of instantaneous
    /// failures across consecutive problems, clearing by itself. Per-call
    /// retries add seconds and the outage lasts tens of them, so what actually
    /// saves the problems is the run pausing between them.
    @Test(.tags(.unit))
    func aBurstOfFaultsAsksTheRunToPauseBetweenProblems() async throws {
        let log = FailureLog()
        #expect(await log.outageCooldown() == nil, "no pause before there is evidence")

        for _ in 0..<FailureLog.outageCooldownThreshold {
            await log.record(RunFailure.capture(Self.guardrailError, recovered: false))
        }
        #expect(await log.outageCooldown() == FailureLog.outageCooldown)
        #expect(await log.retriesSuspended() == false, "still retrying — this may yet clear")

        // The outage clears.
        await log.noteSuccess()
        #expect(await log.outageCooldown() == nil)
    }

    /// Past the point where an outage is a plausible explanation, the run
    /// stops both pausing and retrying: nothing is coming back, and a
    /// 500-problem batch must not spend hours discovering that.
    @Test(.tags(.unit))
    func aLongEnoughStreakStopsThePausingToo() async throws {
        let log = FailureLog()
        for _ in 0..<FailureLog.retrySuspensionThreshold {
            await log.record(RunFailure.capture(Self.guardrailError, recovered: false))
        }
        #expect(await log.retriesSuspended())
        #expect(await log.outageCooldown() == nil, "no more waiting once it is hopeless")
        #expect(await log.faultStreak() == FailureLog.retrySuspensionThreshold)
    }

    /// Only transient faults count toward a burst. A run losing every problem
    /// to refusals is not an outage and must not be paced as one.
    @Test(.tags(.unit))
    func nonTransientFailuresDoNotCountTowardAnOutage() async throws {
        let log = FailureLog()
        for _ in 0..<(FailureLog.outageCooldownThreshold * 2) {
            await log.record(RunFailure.capture(ReasoningKitError.refused("no"), recovered: false))
        }
        #expect(await log.outageCooldown() == nil)
        #expect(await log.retriesSuspended() == false)
    }

    /// The iOS Simulator reports the model as available and then fails every
    /// call with exactly this fault, permanently. Retrying all of them turns a
    /// run that should fail in seconds into one that fails in minutes — and on
    /// a device in a bad state, into hours. After enough consecutive give-ups
    /// the retries stop.
    @Test(.tags(.unit))
    func retriesAreSuspendedOnceAFaultProvesPermanent() async throws {
        let log = FailureLog()
        let policy = Self.instantPolicy

        // Enough failed calls to latch the breaker.
        for _ in 0..<FailureLog.retrySuspensionThreshold {
            let counter = AttemptCounter(failures: .max)
            await #expect(throws: ReasoningKitError.self) {
                _ = try await AppleFMBackend.withTransientRetries(
                    policy: policy, telemetry: log
                ) {
                    if await counter.next() { throw Self.guardrailError }
                    return Self.succeed()
                }
            }
        }
        #expect(await log.retriesSuspended())

        // The next call must fail on its first attempt, not its fourth.
        let counter = AttemptCounter(failures: .max)
        await #expect(throws: ReasoningKitError.self) {
            _ = try await AppleFMBackend.withTransientRetries(
                policy: policy, telemetry: log
            ) {
                if await counter.next() { throw Self.guardrailError }
                return Self.succeed()
            }
        }
        #expect(await counter.attempts == 1, "suspended means one attempt, no retries")
    }

    /// The suspension is a latch, not a verdict: a device that recovers gets
    /// its retries back.
    @Test(.tags(.unit))
    func aSuccessReleasesTheSuspension() async throws {
        let log = FailureLog()
        for _ in 0..<FailureLog.retrySuspensionThreshold {
            let counter = AttemptCounter(failures: .max)
            await #expect(throws: ReasoningKitError.self) {
                _ = try await AppleFMBackend.withTransientRetries(
                    policy: Self.instantPolicy, telemetry: log
                ) {
                    if await counter.next() { throw Self.guardrailError }
                    return Self.succeed()
                }
            }
        }
        #expect(await log.retriesSuspended())

        _ = try await AppleFMBackend.withTransientRetries(
            policy: Self.instantPolicy, telemetry: log
        ) { Self.succeed() }

        #expect(await log.retriesSuspended() == false, "the device came back")
    }

    /// A recovery is itself proof the fault is intermittent, so it must reset
    /// the counter too — otherwise a run that keeps recovering would eventually
    /// latch the breaker and stop protecting itself.
    @Test(.tags(.unit))
    func aRecoveryAlsoResetsTheSuspensionCounter() async throws {
        let log = FailureLog()
        for _ in 0..<(FailureLog.retrySuspensionThreshold - 1) {
            let counter = AttemptCounter(failures: .max)
            await #expect(throws: ReasoningKitError.self) {
                _ = try await AppleFMBackend.withTransientRetries(
                    policy: Self.instantPolicy, telemetry: log
                ) {
                    if await counter.next() { throw Self.guardrailError }
                    return Self.succeed()
                }
            }
        }
        // One call that fails then recovers.
        let counter = AttemptCounter(failures: 1)
        _ = try await AppleFMBackend.withTransientRetries(
            policy: Self.instantPolicy, telemetry: log
        ) {
            if await counter.next() { throw Self.guardrailError }
            return Self.succeed()
        }
        #expect(await log.retriesSuspended() == false)
    }

    /// A deterministic failure must not be retried: retrying a refusal only
    /// burns battery and inflates the call count on an unattended batch.
    @Test(.tags(.unit))
    func aRefusalIsNotRetried() async throws {
        let counter = AttemptCounter(failures: .max)
        let log = FailureLog()

        await #expect(throws: ReasoningKitError.self) {
            _ = try await AppleFMBackend.withTransientRetries(
                policy: Self.instantPolicy, telemetry: log
            ) {
                if await counter.next() { throw ReasoningKitError.refused("guardrail") }
                return Self.succeed()
            }
        }
        #expect(await counter.attempts == 1, "tried once, never again")
    }

    /// Draining is per-arm: one arm's failures must never be attributed to the
    /// next one's row.
    @Test(.tags(.unit))
    func beginClearsThePreviousArmsPendingFailures() async throws {
        let log = FailureLog()
        await log.begin(uniqueID: "p1", arm: .baseline)
        await log.record(RunFailure.capture(ReasoningKitError.timedOut("a")))
        await log.begin(uniqueID: "p1", arm: .enhanced)
        let pending = await log.drainPending()
        #expect(pending.isEmpty, "a new arm starts with no inherited failures")
    }

    // MARK: - How it lands in a run

    /// The row must name the failure, and must not read as a refusal.
    @Test(.tags(.unit))
    func guardrailFailureLandsAsAnErrorRowThatNamesTheCause() async throws {
        let run = try await Self.run(AlwaysFails(error: Self.sensitiveContentError()))
        let row = try #require(run.rows.first)

        #expect(row.baseline.verdict == .error)
        #expect(row.baseline.verdict != .refused, "the content was never judged")

        let failure = try #require(row.baseline.failure, "the row carries the record")
        #expect(failure.category == .guardrailUnavailable)
        #expect(failure.causeSignature == "com.apple.SensitiveContentAnalysisML#15")

        // And it must be readable by a person scanning a spoiled batch.
        #expect(row.baselineText.contains("safety check"))
        #expect(!row.baselineText.contains("The operation couldn't be completed"))
        #expect(row.enhancedTrace.contains { $0.contains("SensitiveContentAnalysisML#15") })
    }

    /// Every failing row carries a record, whatever the category.
    @Test(.tags(.unit))
    func everyFailingRowCarriesItsRecord() async throws {
        let run = try await Self.run(AlwaysFails(error: ReasoningKitError.refused("guardrail")))
        let row = try #require(run.rows.first)
        #expect(row.baseline.verdict == .refused)
        #expect(row.baseline.failure?.category == .refused)
        #expect(row.enhanced.failure?.category == .refused)
    }

    /// A successful run records no failure at all — the field is not a
    /// dumping ground for optional diagnostics.
    @Test(.tags(.unit))
    func successfulRowsCarryNoFailure() async throws {
        let run = try await Self.run(MockTextGenerator(script: ["\\boxed{2}"]))
        let row = try #require(run.rows.first)
        #expect(row.baseline.verdict == .correct)
        #expect(row.baseline.failure == nil)
    }

    // MARK: - Aggregation

    /// The second question a spoiled batch raises, after "what happened here":
    /// what is going wrong most often.
    @Test(.tags(.unit))
    func breakdownCountsByCategorySignatureAndArm() {
        let guardrailFailure = RunFailure.capture(
            ReasoningKitError.guardrailUnavailable(
                domain: "com.apple.SensitiveContentAnalysisML", code: 15, detail: "x"),
            arm: .baseline)
        let anotherGuardrail = RunFailure.capture(
            ReasoningKitError.guardrailUnavailable(
                domain: "com.apple.SensitiveContentAnalysisML", code: 15, detail: "x"),
            arm: .enhanced)
        let throttle = RunFailure.capture(
            ReasoningKitError.rateLimited(resetDate: nil), arm: .enhanced)

        let breakdown = FailureBreakdown(
            terminal: [guardrailFailure, anotherGuardrail],
            recovered: [throttle],
            attemptCount: 100)

        let categories = breakdown.byCategory()
        #expect(categories.first?.category == .guardrailUnavailable)
        #expect(categories.first?.count == 2)

        let signatures = breakdown.bySignature()
        #expect(signatures.first?.signature == "com.apple.SensitiveContentAnalysisML#15")
        #expect(signatures.first?.count == 2)

        let arms = breakdown.byArm()
        #expect(arms.first(where: { $0.arm == .enhanced })?.count == 2)
        #expect(arms.first(where: { $0.arm == .baseline })?.count == 1)

        // Recovered failures count toward the rate: a run that retried its way
        // to a clean score still met them.
        #expect(breakdown.all.count == 3)
        #expect(abs(breakdown.attemptFailureRate - 0.03) < 1e-9)
        #expect(breakdown.byCategory(includeRecovered: false).count == 1)
    }

    /// The breakdown for a real run reads the rows, so it can never drift from
    /// them and older saved runs get the same analysis.
    @Test(.tags(.unit))
    func breakdownOfARunReadsItsRows() async throws {
        let run = try await Self.run(AlwaysFails(error: Self.sensitiveContentError()))
        let breakdown = FailureBreakdown.of(run)
        #expect(breakdown.terminal.count == 2, "both arms failed")
        #expect(breakdown.byCategory().first?.category == .guardrailUnavailable)
    }

    // MARK: - Compatibility

    /// `ComparisonStore.loadAll` drops anything that throws, so a run saved
    /// before these fields existed must still decode or it silently disappears
    /// from the user's shelf.
    @Test(.tags(.unit))
    func runsSavedBeforeFailureTelemetryStillDecode() throws {
        let legacy = """
        {
          "config": {"bestOfN":3,"bestOfNEnabled":false,"baseSeed":0,"cotEnabled":true,
            "cotPrompt":"Explain step by step.","earlyStopOnMajority":true,"maxNewTokens":1024,
            "promptVariant":"bookDefault","refinementEnabled":false,"refinementIterations":1,
            "sampleCount":5,"selfConsistencyEnabled":true,"temperature":0.8,
            "tiebreak":"firstAppearance","topP":0.9},
          "dataset": "dev25",
          "finishedAt": 774000000.0,
          "id": "5E9B6C1E-0E5E-4D8E-9E7A-2C7B1F0A9D31",
          "interrupted": false,
          "metrics": {"charactersPerSecond":10.0,"modelCalls":2,"peakThermalState":"nominal",
            "totalResponseCharacters":20,"wallTime":2.0},
          "rows": [],
          "startedAt": 773999998.0,
          "totalProblems": 0
        }
        """
        let run = try JSONDecoder().decode(ComparisonRun.self, from: Data(legacy.utf8))
        #expect(run.dataset == "dev25")
        #expect(run.recoveredFailures.isEmpty, "absent telemetry decodes as none, not a throw")
        #expect(run.droppedRecoveredFailures == 0)
    }

    /// The real thing: three rows lifted from the MATH-500 run that prompted
    /// this work, saved by a build that had none of these fields. It is on the
    /// user's phone and it is resumable, so a decode that threw would delete
    /// hours of work from the shelf without a word — `loadAll` drops anything
    /// that fails.
    ///
    /// It also preserves what the failure used to look like, which is the
    /// whole argument for the change: one useless sentence, no domain, no
    /// code, nothing to aggregate.
    @Test(.tags(.unit))
    func theRunThatPromptedThisStillDecodes() throws {
        let run = try Fixtures.load(ComparisonRun.self, from: "spoiled_math500_run.json")

        #expect(run.dataset == "math500")
        #expect(run.interrupted)
        #expect(run.rows.count == 3)
        #expect(run.recoveredFailures.isEmpty)
        #expect(run.outageCooldowns == 0)

        // No structured failure — that is the point. The old build had nowhere
        // to put one.
        let failedRow = try #require(run.rows.first { $0.baseline.verdict == .error })
        #expect(failedRow.baseline.failure == nil)
        #expect(failedRow.baselineText.contains("SensitiveContentAnalysisML error 15"))
        #expect(failedRow.baselineText.contains("The operation couldn’t be completed"))

        // The tell that made it diagnosable: it failed instantly. A content
        // check that reached a verdict cannot return this fast, which is why
        // the category is `.guardrailUnavailable` and not `.refused`.
        #expect(failedRow.baseline.latency < 0.5)
    }

    /// A run carrying telemetry round-trips it.
    @Test(.tags(.unit))
    func failureTelemetryRoundTripsThroughTheStore() throws {
        let failure = RunFailure.capture(
            ReasoningKitError.guardrailUnavailable(
                domain: "com.apple.SensitiveContentAnalysisML", code: 15, detail: "boom"),
            attempts: 3, recovered: true, arm: .enhanced, uniqueID: "p1")
        let row = ComparisonRow(
            uniqueID: "p1",
            baseline: EvalRow(
                uniqueID: "p1", verdict: .error, extractedAnswer: "", tokenCount: nil,
                latency: 1, responseLength: 0, failure: failure),
            enhanced: EvalRow(
                uniqueID: "p1", verdict: .correct, extractedAnswer: "2", tokenCount: nil,
                latency: 1, responseLength: 10),
            baselineText: "", enhancedText: "", enhancedTrace: [])
        let run = ComparisonRun(
            id: UUID(), dataset: "dev25", config: TechniqueConfig(),
            startedAt: Date(), finishedAt: Date(), rows: [row], totalProblems: 1,
            interrupted: false,
            metrics: RunMetrics(
                wallTime: 1, totalResponseCharacters: 10, charactersPerSecond: 10,
                modelCalls: 2, batteryStart: nil, batteryEnd: nil, peakThermalState: "nominal"),
            recoveredFailures: [failure],
            droppedRecoveredFailures: 7)

        let data = try JSONEncoder().encode(run)
        let decoded = try JSONDecoder().decode(ComparisonRun.self, from: data)

        #expect(decoded.recoveredFailures.count == 1)
        #expect(decoded.droppedRecoveredFailures == 7)
        let decodedFailure = try #require(decoded.rows.first?.baseline.failure)
        #expect(decodedFailure.category == .guardrailUnavailable)
        #expect(decodedFailure.attempts == 3)
        #expect(decodedFailure.causeSignature == "com.apple.SensitiveContentAnalysisML#15")
    }

    /// The retention cap must be reported, not silently applied — a truncated
    /// count that looks exact is worse than no count.
    @Test(.tags(.unit))
    func recoveredFailuresBeyondTheLimitAreCountedNotDroppedSilently() async {
        let log = FailureLog()
        await log.begin(uniqueID: "p", arm: .baseline)
        for _ in 0..<(FailureLog.retainedRecoveredLimit + 25) {
            await log.record(RunFailure.capture(
                ReasoningKitError.timedOut("x"), recovered: true))
        }
        let kept = await log.recovered()
        let dropped = await log.droppedRecoveredCount()
        #expect(kept.count == FailureLog.retainedRecoveredLimit)
        #expect(dropped == 25)
    }
}

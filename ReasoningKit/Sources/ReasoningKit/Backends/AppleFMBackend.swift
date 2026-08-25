import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's built-in on-device model behind the Foundation Models framework —
/// the one backend in this project. Originally the demo app's single-turn
/// call, refactored to the `TextGenerator` protocol (ch. 1 amendment).
///
/// What this backend can never do is as load-bearing as what it can: no
/// logits, no logprobs, no token IDs, no weight swaps. `BackendRegistry`
/// declares exactly that, and Ch01's pin test keeps it honest.
public struct AppleFMBackend: TextGenerator {
    /// How hard `generate` tries to ride out a rate limit before giving up.
    /// A property rather than a constant so a long sweep can widen it and the
    /// tests can shrink it; the defaults suit an unattended batch.
    public struct RetryPolicy: Sendable, Equatable {
        /// Retries *after* the initial attempt.
        public var maxRetries: Int
        /// First backoff when the framework offers no reset hint; doubles.
        public var baseDelay: TimeInterval
        /// Ceiling on any single wait, hint-driven or not. A batch must not
        /// park for an hour on one bad `resetDate`.
        public var maxDelay: TimeInterval
        /// First backoff for a transient *fault* — a safety check that failed
        /// to run, a timeout — as opposed to a throttle.
        ///
        /// Much shorter than `baseDelay`, and deliberately so. A rate limit is
        /// the system telling us to slow down, so the wait has to be long
        /// enough to mean something. An internal fault carries no such
        /// message: waiting eight seconds does not make the classifier more
        /// likely to load. Backing both off on the same schedule would add
        /// hours to a 500-problem run for no benefit.
        public var faultBaseDelay: TimeInterval

        public init(
            maxRetries: Int = 3,
            baseDelay: TimeInterval = 2,
            maxDelay: TimeInterval = 60,
            faultBaseDelay: TimeInterval = 0.5
        ) {
            self.maxRetries = maxRetries
            self.baseDelay = baseDelay
            self.maxDelay = maxDelay
            self.faultBaseDelay = faultBaseDelay
        }
    }

    public let id: BackendID = .appleFM
    public var capabilities: BackendCapabilities { BackendRegistry.capabilities(for: .appleFM) }
    public var retryPolicy: RetryPolicy
    /// Where failed attempts are recorded. Optional because most callers only
    /// want text out; a run that wants to know how hard the device fought to
    /// produce that text passes one in.
    public var telemetry: FailureLog?

    public init(retryPolicy: RetryPolicy = RetryPolicy(), telemetry: FailureLog? = nil) {
        self.retryPolicy = retryPolicy
        self.telemetry = telemetry
    }

    /// Whether the FoundationModels framework exists at runtime on this OS.
    /// (Distinct from `status`: the framework can be present while the model
    /// is not ready or the device not eligible.)
    public static var isRuntimeAvailable: Bool {
        #if canImport(FoundationModels)
        return true
        #else
        return false
        #endif
    }

    /// Maps `SystemLanguageModel.default.availability` into `BackendStatus`
    /// (Ch01 test 1). Safe to call synchronously and often.
    public var status: BackendStatus {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .deviceNotEligible
            case .appleIntelligenceNotEnabled:
                return .notEnabled
            case .modelNotReady:
                return .modelNotReady
            @unknown default:
                return .other("Unknown unavailable reason: \(String(describing: reason))")
            }
        @unknown default:
            return .other("Unknown availability case")
        }
        #else
        return .other("FoundationModels framework is not available on this platform.")
        #endif
    }

    public func generate(_ req: GenerationRequest) async throws -> GenerationResult {
        #if canImport(FoundationModels)
        return try await Self.withTransientRetries(
            policy: retryPolicy, telemetry: telemetry
        ) {
            try await respondOnce(req)
        }
        #else
        throw ReasoningKitError.backendUnavailable(.appleFM, reason: "FoundationModels framework is not available on this platform.")
        #endif
    }

    /// Runs `attempt`, retrying every transient failure within `policy` and
    /// recording what happened.
    ///
    /// Deliberately free of any FoundationModels dependency and generic over
    /// the work: this — not the framework call it wraps — is the behaviour
    /// worth pinning, and the Mac build has no model to drive it with.
    ///
    /// Exactly one failure is recorded per call, never one per attempt. Three
    /// retries of one throttle are one failure met three times, and counting
    /// them separately would inflate every rate this telemetry exists to
    /// measure.
    static func withTransientRetries(
        policy: RetryPolicy,
        telemetry: FailureLog?,
        now: @Sendable () -> Date = { Date() },
        attempt work: () async throws -> GenerationResult
    ) async throws -> GenerationResult {
        var attempt = 1
        var lastTransient: Error?
        while true {
            do {
                let result = try await work()
                // A call that succeeded only after fighting through transient
                // failures still met them. Recording it here is the only place
                // that ever shows up — the row it produced looks perfect.
                if let lastTransient {
                    await telemetry?.record(RunFailure.capture(
                        lastTransient, attempts: attempt, recovered: true))
                } else {
                    await telemetry?.noteSuccess()
                }
                return result
            } catch {
                // Every transient category retries, not just throttling: a
                // safety check that failed to run and a framework timeout are
                // as re-runnable as a rate limit, and on a long unattended
                // batch they are what actually spoils the numbers.
                // A fault that has defeated every retry for several calls
                // running is not intermittent; it is the state of the device.
                // Retrying the rest of the batch only delays finding out.
                let suspended = await telemetry?.retriesSuspended() ?? false
                let transient = (error as? ReasoningKitError)?.isTransient ?? false
                guard transient, !suspended, attempt <= policy.maxRetries else {
                    await telemetry?.record(RunFailure.capture(
                        error, attempts: attempt, recovered: false))
                    throw error
                }
                lastTransient = error
                // Task.sleep throws on cancellation, so a stopped run does not
                // sit out the remaining backoff before noticing.
                try await Task.sleep(for: retryDelay(
                    retry: attempt, for: error, policy: policy, now: now()))
                attempt += 1
            }
        }
    }

    /// Recognises a failure of Apple's on-device safety classifier and
    /// translates it into `.guardrailUnavailable`; returns nil for anything
    /// else, so callers can fall through to the framework's own error types.
    ///
    /// The classifier that gates Foundation Models lives in the private
    /// `SensitiveContentAnalysisML` framework (its `SCMLSafetyGuardrail` runs
    /// a model of its own behind an asset lock and a semaphore). When that
    /// machinery fails to run — as opposed to running and judging the content
    /// unsafe — the framework leaks its `NSError` straight through
    /// `session.respond` rather than converting it into a
    /// `LanguageModelError.guardrailViolation`. It therefore matches no
    /// framework case, and before this it reached a run as an anonymous
    /// `.error` whose only description was "The operation couldn't be
    /// completed."
    ///
    /// The chain is walked, not just the top level: the subsystem's error is
    /// sometimes wrapped by the time it surfaces.
    ///
    /// Free of any FoundationModels dependency on purpose — it is plain
    /// `NSError` inspection, so it stays testable on every platform.
    static func guardrailSubsystemFailure(_ error: Error) -> ReasoningKitError? {
        let ns = error as NSError
        if RunFailure.isGuardrailSubsystem(ns.domain) {
            return .guardrailUnavailable(
                domain: ns.domain, code: ns.code, detail: ns.localizedDescription)
        }
        guard let hit = RunFailure.chain(of: error)
            .first(where: { RunFailure.isGuardrailSubsystem($0.domain) })
        else { return nil }
        return .guardrailUnavailable(
            domain: hit.domain, code: hit.code,
            detail: "surfaced beneath \(ns.domain) \(ns.code): \(hit.message)")
    }

    /// How long to wait before retry number `retry` (1-based). Prefers the
    /// framework's `resetDate` when it gives one and otherwise doubles from
    /// `baseDelay`. Both paths clamp to `maxDelay`, and a `resetDate` already
    /// in the past means the window has reopened — never a negative wait.
    static func retryDelay(
        retry: Int, resetDate: Date?, policy: RetryPolicy, now: Date = Date()
    ) -> Duration {
        let seconds: TimeInterval
        if let resetDate {
            seconds = resetDate.timeIntervalSince(now)
        } else {
            seconds = policy.baseDelay * pow(2, Double(max(0, retry - 1)))
        }
        return .seconds(min(max(0, seconds), policy.maxDelay))
    }

    /// The wait for a specific error. Throttling keeps the long schedule
    /// above; a transient fault gets the short one, because the two are asking
    /// for different things (see `RetryPolicy.faultBaseDelay`).
    static func retryDelay(
        retry: Int, for error: Error, policy: RetryPolicy, now: Date = Date()
    ) -> Duration {
        if case .rateLimited(let resetDate) = error as? ReasoningKitError {
            return retryDelay(retry: retry, resetDate: resetDate, policy: policy, now: now)
        }
        let seconds = policy.faultBaseDelay * pow(2, Double(max(0, retry - 1)))
        return .seconds(min(max(0, seconds), policy.maxDelay))
    }

    public func stream(_ req: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                #if canImport(FoundationModels)
                do {
                    let session = LanguageModelSession(model: .default)
                    let options = Self.generationOptions(for: req)
                    let start = Date()
                    var cumulative = ""
                    for try await snapshot in session.streamResponse(to: req.prompt, options: options) {
                        let text = snapshot.content
                        // Snapshots are cumulative; emit only the new suffix.
                        if text.count > cumulative.count {
                            continuation.yield(.delta(String(text.dropFirst(cumulative.count))))
                        }
                        cumulative = text
                    }
                    let wallTime = Date().timeIntervalSince(start)
                    continuation.yield(.completed(GenerationResult(
                        text: cumulative,
                        tokenCount: nil,
                        wallTime: wallTime,
                        tokensPerSecond: nil,
                        sampling: req.sampling,
                        backend: .appleFM,
                        finishReason: nil
                    )))
                    continuation.finish()
                } catch {
                    // Same vocabulary as `generate`, minus the retry: a
                    // streaming caller is interactive and can decide itself.
                    continuation.finish(throwing: Self.mapped(error))
                }
                #else
                continuation.finish(throwing: ReasoningKitError.backendUnavailable(
                    .appleFM, reason: "FoundationModels framework is not available on this platform."))
                #endif
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    #if canImport(FoundationModels)
    /// One attempt, framework errors already translated. The retry loop lives
    /// in `generate`; this stays single-shot so the mapping has one home.
    private func respondOnce(_ req: GenerationRequest) async throws -> GenerationResult {
        // Fresh session per request: these are single-turn experiment calls,
        // not chat. (The app's multi-turn ChatEngine keeps its own sessions.)
        let session = LanguageModelSession(model: .default)
        let options = Self.generationOptions(for: req)
        let start = Date()
        do {
            // Non-streaming on purpose: the SDK notes `respond` is the lower
            // rate-limit risk for background work, which is what a batch is.
            let response = try await session.respond(to: req.prompt, options: options)
            let wallTime = Date().timeIntervalSince(start)
            return GenerationResult(
                text: response.content,
                tokenCount: nil, // The API hides tokens; nil is the honest value.
                wallTime: wallTime,
                tokensPerSecond: nil,
                sampling: req.sampling,
                backend: .appleFM,
                finishReason: nil
            )
        } catch {
            throw Self.mapped(error)
        }
    }

    /// Translates the framework's error vocabulary into ours. iOS/macOS 27
    /// replaced `LanguageModelSession.GenerationError` with `LanguageModelError`;
    /// both are read, since the package still deploys to 26 and the deprecated
    /// enum is what a 26 device throws. The `_version` check gates on the SDK
    /// actually declaring the new type — the Mac build (`swift test`) still
    /// runs against the 26 SDK, where naming it would not compile.
    ///
    /// Everything the harness reports on is translated; anything else
    /// propagates untouched rather than being flattened.
    static func mapped(_ error: Error) -> Error {
        // Checked before the framework enums: Apple's safety classifier can
        // fail to *run*, and when it does the framework leaks the subsystem's
        // own NSError instead of converting it into a guardrail violation. It
        // is not any `LanguageModelError` case, so without this it would reach
        // a run as an anonymous `.error` reading "The operation couldn't be
        // completed." It is also transient, which is the part that matters.
        if let guardrail = guardrailSubsystemFailure(error) { return guardrail }

        #if canImport(FoundationModels, _version: 2.0)
        if #available(iOS 27.0, macOS 27.0, *), let modern = error as? LanguageModelError {
            switch modern {
            case .guardrailViolation, .refusal:
                return ReasoningKitError.refused(
                    modern.errorDescription ?? modern.debugDescription)
            case .rateLimited(let limit):
                return ReasoningKitError.rateLimited(resetDate: limit.resetDate)
            case .contextSizeExceeded(let context):
                return ReasoningKitError.contextOverflow(
                    "\(context.tokenCount) tokens against a \(context.contextSize)-token window — lower maxNewTokens or shorten the prompt")
            case .timeout(let context):
                return ReasoningKitError.timedOut(context.debugDescription)
            default:
                return error
            }
        }
        #endif
        if let legacy = error as? LanguageModelSession.GenerationError {
            switch legacy {
            case .guardrailViolation, .refusal:
                // The system model declined (plan §6.5). Surface as
                // `.refused` so the eval harness records its own verdict
                // category instead of counting a guardrail hit as "wrong".
                return ReasoningKitError.refused(
                    legacy.errorDescription ?? String(describing: legacy))
            case .rateLimited:
                // The 26 API carries no reset hint; our own backoff decides.
                return ReasoningKitError.rateLimited(resetDate: nil)
            case .exceededContextWindowSize:
                return ReasoningKitError.contextOverflow(
                    legacy.errorDescription
                        ?? "prompt plus response cap exceeded the model's context window")
            default:
                return error
            }
        }
        return error
    }

    /// Maps our `SamplingSpec` onto `GenerationOptions`. The knobs exist
    /// (greedy / temperature / top-p threshold / seed) but their internals are
    /// hidden: the book's §4.5 nucleus rule (is the boundary token included?)
    /// cannot be verified from outside — only characterized behaviorally.
    static func generationOptions(for req: GenerationRequest) -> GenerationOptions {
        switch req.sampling.mode {
        case .greedy:
            return GenerationOptions(
                sampling: .greedy,
                maximumResponseTokens: req.maxNewTokens)
        case .sampled(let temperature, let topP):
            let sampling: GenerationOptions.SamplingMode?
            if let topP {
                sampling = .random(probabilityThreshold: topP, seed: req.sampling.seed)
            } else if let seed = req.sampling.seed {
                // No nucleus filter requested, but a seed is: top-p 1.0 keeps
                // the full distribution while letting us pass the seed through.
                sampling = .random(probabilityThreshold: 1.0, seed: seed)
            } else {
                sampling = nil // framework default sampling
            }
            return GenerationOptions(
                sampling: sampling,
                temperature: temperature,
                maximumResponseTokens: req.maxNewTokens)
        }
    }
    #endif
}

import Foundation

/// Collects failures as a run produces them.
///
/// It exists because of one asymmetry: a failure that a retry recovers from is
/// invisible to everything downstream. The row is fine, the score is fine, and
/// the only evidence that the device is struggling has already been discarded
/// by the time anyone looks. Those recovered failures are the leading
/// indicator — a run whose guardrail failure rate is climbing is a run whose
/// numbers are about to stop meaning anything.
///
/// The backend records; the engine stamps context and drains. Injected rather
/// than global so tests can assert on exactly what one run recorded, and so two
/// runs can never write into each other's telemetry.
public actor FailureLog {
    /// Recovered failures kept in memory (and therefore persisted with the
    /// run). A run that trips thousands of these has a much bigger problem
    /// than the loss of its tail, and an unbounded array here would be
    /// carried into every saved-run JSON on the phone.
    public static let retainedRecoveredLimit = 500

    // Two failure shapes have to be told apart, and they look identical for
    // the first few calls.
    //
    // A real MATH-500 run on iOS 27 lost 21 of 82 arms, and the losses were
    // not scattered: they came in bursts of consecutive problems, every one
    // failing in under a tenth of a second. That is not a content check
    // reaching a verdict — it is the safety classifier being unavailable and
    // failing instantly. Each burst ended by itself. Because the failures were
    // instant the run sprinted through nine problems' worth of calls during
    // one outage that, in wall-clock terms, lasted seconds.
    //
    // The other shape is the model simply not being there — the iOS Simulator,
    // or a device in a bad state — where every call fails the same way forever.
    //
    // Per-call retries are too short to ride out the first (they add seconds;
    // the outage lasts tens of seconds) and too expensive to spend on the
    // second. So the run pauses between problems while a burst is underway,
    // which paces it through an outage instead of racing through it, and gives
    // up on both pausing and retrying once the evidence says nothing is coming
    // back.

    /// Consecutive terminal transient faults before the run starts pausing
    /// between problems. Roughly two problems' worth, since a failed problem
    /// gives up once per arm.
    public static let outageCooldownThreshold = 4

    /// How long to pause between problems while a burst is underway. Fixed
    /// rather than escalating: the job is to pace the run through an outage of
    /// tens of seconds, and an escalating wait would mostly punish the case
    /// where nothing is coming back.
    public static let outageCooldown = Duration.seconds(10)

    /// Consecutive terminal transient faults — with no success at all in
    /// between — before the run stops both retrying and pausing. Roughly eight
    /// problems: long enough that no plausible outage is still being waited
    /// out, short enough that a run against a model that isn't there finishes
    /// in a couple of minutes instead of hours.
    public static let retrySuspensionThreshold = 16

    private var currentUniqueID: String?
    private var currentArm: EvalArm?
    private var consecutiveTerminalFaults = 0
    /// Failures for the arm in flight, awaiting `drainPending`.
    private var pending: [RunFailure] = []
    /// Every recovered failure of the run so far, up to the retention limit.
    private var recoveredStore: [RunFailure] = []
    /// Recovered failures dropped past the limit — reported, never silent.
    private var recoveredDropped = 0

    public init() {}

    /// Names the problem and arm that subsequent records belong to, and clears
    /// anything the previous arm left behind.
    public func begin(uniqueID: String?, arm: EvalArm?) {
        currentUniqueID = uniqueID
        currentArm = arm
        pending = []
    }

    /// Files a failure against the current context. `arm` and `uniqueID` on the
    /// incoming record are filled in from the context when absent, so the
    /// backend never has to know which problem it is serving.
    public func record(_ failure: RunFailure) {
        var stamped = failure
        if stamped.uniqueID == nil { stamped.uniqueID = currentUniqueID }
        if stamped.arm == nil { stamped.arm = currentArm }
        pending.append(stamped)
        if stamped.recovered {
            if recoveredStore.count < Self.retainedRecoveredLimit {
                recoveredStore.append(stamped)
            } else {
                recoveredDropped += 1
            }
            // A recovery proves the fault really is transient.
            consecutiveTerminalFaults = 0
        } else if stamped.category.isTransient {
            consecutiveTerminalFaults += 1
        }
    }

    /// Called when a generation succeeds, so a device that comes back works
    /// its way out of the suspension.
    public func noteSuccess() {
        consecutiveTerminalFaults = 0
    }

    /// Whether to stop retrying transient failures for now. True only once the
    /// streak is long enough that nothing is plausibly coming back; released
    /// by any success.
    public func retriesSuspended() -> Bool {
        consecutiveTerminalFaults >= Self.retrySuspensionThreshold
    }

    /// How long the run should wait before starting the next problem, or nil
    /// to carry straight on.
    ///
    /// Non-nil only in the middle of a burst — long enough a streak to believe
    /// an outage is underway, but not so long that nothing is coming back.
    /// Waiting here is what actually saves the problems: the per-call retries
    /// add seconds, and the outages that spoiled the reported run lasted tens.
    public func outageCooldown() -> Duration? {
        guard consecutiveTerminalFaults >= Self.outageCooldownThreshold,
              consecutiveTerminalFaults < Self.retrySuspensionThreshold
        else { return nil }
        return Self.outageCooldown
    }

    /// Consecutive terminal transient faults, for the run record and tests.
    public func faultStreak() -> Int { consecutiveTerminalFaults }

    /// Takes the failures recorded since the last `begin`, leaving the log
    /// empty for the next arm.
    public func drainPending() -> [RunFailure] {
        defer { pending = [] }
        return pending
    }

    /// Every recovered failure the run has seen, up to the retention limit.
    public func recovered() -> [RunFailure] { recoveredStore }

    /// How many recovered failures were dropped past the retention limit.
    public func droppedRecoveredCount() -> Int { recoveredDropped }

    /// Forgets everything. Used between runs that share a log.
    public func reset() {
        currentUniqueID = nil
        currentArm = nil
        pending = []
        recoveredStore = []
        recoveredDropped = 0
    }
}

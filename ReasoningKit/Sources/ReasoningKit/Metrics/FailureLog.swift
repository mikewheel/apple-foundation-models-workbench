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

    /// Consecutive give-ups on a transient failure with no success between
    /// them. Past `retrySuspensionThreshold` the fault is not transient at
    /// all — it is this device, now — and retrying every remaining call is
    /// pure cost. See `retriesSuspended`.
    public static let retrySuspensionThreshold = 3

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

    /// Whether to stop retrying transient failures for now.
    ///
    /// Retrying is worth it when a fault is genuinely intermittent. When every
    /// call fails the same way no matter how often it is retried — the model
    /// is not there at all, which is what the iOS Simulator looks like, and
    /// what a device in a bad state looks like too — the retries only multiply
    /// the time a doomed run takes to finish. On a 500-problem batch that is
    /// the difference between finding out in minutes and finding out in hours.
    ///
    /// Latched by consecutive give-ups, released by any success.
    public func retriesSuspended() -> Bool {
        consecutiveTerminalFaults >= Self.retrySuspensionThreshold
    }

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

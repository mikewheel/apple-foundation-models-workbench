import Testing

// The five suite tags (plan R4). Two test plans exist: UnitOnly (.unit only)
// and DeviceFull (everything except .heavy). Enforcement is runtime-condition
// based (see TestEnvironment) so plain `swift test` behaves identically to
// the Xcode test plans.
extension Tag {
    /// Pure Swift, no model, runs anywhere (CI, simulator).
    @Tag static var unit: Tag
    /// Needs the phone (or an Apple Silicon Mac with the same artifacts):
    /// loads a model, touches Foundation Models availability, etc.
    @Tag static var device: Tag
    /// Compares device output against recorded golden fixtures from the Mac.
    @Tag static var parity: Tag
    /// Long-running (multi-sample evals, sweeps). Excluded from default test
    /// plans; run explicitly, plugged in.
    @Tag static var heavy: Tag
    /// Intentionally red until a project milestone lands. Never deleted to
    /// make CI green; these ARE the roadmap.
    @Tag static var milestone: Tag
}

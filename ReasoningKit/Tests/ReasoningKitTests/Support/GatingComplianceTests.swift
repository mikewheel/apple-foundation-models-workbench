import Foundation
import Testing

/// Defense in depth for the test plans (plan R4): plan semantics are enforced
/// by per-test `.enabled(if:)` gates via `TestEnvironment`, which is
/// convention-based — a future `.device`/`.parity`/`.heavy`/`.milestone` test
/// that forgets its gate would silently run (and fail) under the UnitOnly
/// plan. This meta-test pins the convention by scanning the chapter sources.
///
/// It can only run where the source tree exists (a dev Mac / CI checkout),
/// and skips cleanly in an installed on-device test bundle.
@Suite("Test-plan gating compliance")
struct GatingComplianceTests {
    /// Tests/ReasoningKitTests/, derived from this file's own location.
    static let testSourceDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Support/
        .deletingLastPathComponent()   // ReasoningKitTests/

    static var sourceTreeAvailable: Bool {
        FileManager.default.fileExists(
            atPath: testSourceDir.appendingPathComponent("Ch01_FoundationsTests.swift").path)
    }

    @Test(
        .tags(.unit),
        .enabled(if: sourceTreeAvailable, "Chapter test sources not on disk (installed test bundle)."))
    func everyNonUnitTestCarriesAPlanGate() throws {
        let files = try FileManager.default
            .contentsOfDirectory(at: Self.testSourceDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Ch") && $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // Chapters 1–5. The book's 6–8 need weight updates and per-token
        // logprobs, so they are out of scope here (see docs/divergences.md).
        #expect(files.count == 5, "all five in-scope chapter suites are on disk")

        let nonUnitTags = [".device", ".parity", ".heavy", ".milestone"]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            // Each chunk after an "@Test" up to its "func " keyword is that
            // test's attribute/trait block.
            let chunks = source.components(separatedBy: "@Test").dropFirst()
            for chunk in chunks {
                guard let funcRange = chunk.range(of: "func ") else { continue }
                let traits = chunk[..<funcRange.lowerBound]
                let name = chunk[funcRange.upperBound...].prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" })
                let isNonUnit = nonUnitTags.contains { traits.contains($0) }
                if isNonUnit {
                    #expect(traits.contains(".enabled("),
                            "\(file.lastPathComponent)/\(name): non-unit test must carry a plan gate (see TestEnvironment)")
                }
            }
        }
    }
}

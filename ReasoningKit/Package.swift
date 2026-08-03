// swift-tools-version: 6.2
//
// ReasoningKit — all logic for the "Build a Reasoning Model (From Scratch)"
// iOS 27 adaptation lives in this local package. The ReasoningLab app depends
// on it; tests are Swift Testing (`import Testing`), never XCTest (R4).
//
// Platforms: macOS 26 is the Mac-side floor (FoundationModels exists there, and
// `swift test` on the Mac runs the `.unit` suite). iOS 26 keeps the package
// linkable from the app; iOS-27-only API must be availability-gated where it
// appears (see AppleFMBackend's LanguageModelError handling).
import PackageDescription

let package = Package(
    name: "ReasoningKit",
    platforms: [
        .macOS("26.0"),
        .iOS("26.0"),
    ],
    products: [
        .library(name: "ReasoningKit", targets: ["ReasoningKit"])
    ],
    targets: [
        .target(
            name: "ReasoningKit",
            resources: [
                // MATH-500 (MIT-licensed; HuggingFaceH4/MATH-500) plus the
                // fixed 25-problem dev subset, stratified 5 per level 1–5 —
                // bundled so MathDataset loads them on-device (plan §3).
                .copy("Resources/math500_test.json"),
                .copy("Resources/dev25.json"),
            ]
        ),
        .testTarget(
            name: "ReasoningKitTests",
            dependencies: ["ReasoningKit"],
            resources: [
                // JSON goldens recorded on the Mac by tools/record_fixtures.py
                // (plan §3). The directory ships with the test bundle so `.parity`
                // tests can gate on fixture presence and skip cleanly when a
                // fixture has not been recorded yet.
                .copy("Fixtures")
            ]
        ),
    ]
)

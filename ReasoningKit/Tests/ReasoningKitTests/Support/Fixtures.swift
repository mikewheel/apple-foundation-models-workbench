import Foundation
import Testing
import ReasoningKit

/// Loader for the JSON goldens recorded by `tools/record_fixtures.py`
/// (plan §3). `.parity` tests gate on `Fixtures.exists(...)` so an unrecorded
/// fixture is a clean skip naming the recording command, never a confusing
/// failure.
///
/// One golden remains in this scope: `verifier_corpus.json`, which pins the
/// Swift grader against the book's Python `grade_answer`. It needs no model —
/// it is text in, verdict out — so parity with the book stays available even
/// though the book's model does not.
enum Fixtures {
    static let recordingHint = "Record it with `uv run tools/record_fixtures.py` on the Mac, then re-run."

    /// The bundled Fixtures directory (copied test resource).
    static var directory: URL? {
        Bundle.module.url(forResource: "Fixtures", withExtension: nil)
    }

    static func url(_ name: String) -> URL? {
        guard let dir = directory else { return nil }
        let candidate = dir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    static func exists(_ name: String) -> Bool {
        url(name) != nil
    }

    static func skipMessage(_ name: String) -> Comment {
        Comment(rawValue: "Fixture \(name) not recorded yet. \(recordingHint)")
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) throws -> T {
        guard let url = url(name) else {
            throw ReasoningKitError.resourceMissing("\(name) — \(recordingHint)")
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Raw string contents (for CSV fixtures).
    static func loadText(_ name: String) throws -> String {
        guard let url = url(name) else {
            throw ReasoningKitError.resourceMissing("\(name) — \(recordingHint)")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

// MARK: - Fixture schema (plan §3)

/// verifier_corpus.json: (model_answer, ground_truth, verdict) triples where
/// verdict is the output of the book's actual `grade_answer`, produced by
/// running it (tools/record_fixtures.py). `extract_first` marks rows that are
/// full model responses: those grade `extract_final_candidate(model_answer)`
/// rather than the raw string, mirroring the harness pipeline.
struct VerifierCorpusEntry: Codable {
    var modelAnswer: String
    var groundTruth: String
    var verdict: Bool
    var extractFirst: Bool

    enum CodingKeys: String, CodingKey {
        case modelAnswer = "model_answer"
        case groundTruth = "ground_truth"
        case verdict
        case extractFirst = "extract_first"
    }
}

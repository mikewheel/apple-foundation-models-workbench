import Foundation
import Testing
import ReasoningKit

/// Loader for the JSON goldens recorded on the Mac by
/// `tools/record_fixtures.py` (plan §3). `.parity` tests gate on
/// `Fixtures.exists(...)` so an unrecorded fixture is a clean skip naming the
/// recording command, never a confusing failure.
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

// MARK: - Fixture schemas (plan §3)

/// tokenizer_cases.json: exact token IDs from the book's Qwen3Tokenizer.
struct TokenizerCaseFixture: Codable {
    var text: String
    /// "base" or "reasoning"
    var variant: String
    var ids: [Int]
}

/// greedy_golden_qwen3base.json: prompt → first 32 greedy token IDs from the
/// exported artifact on the Mac (never the PyTorch bf16 model — plan §6.1).
struct GreedyGoldenFixture: Codable {
    var prompt: String
    var tokenIDs: [Int]

    enum CodingKeys: String, CodingKey {
        case prompt
        case tokenIDs = "token_ids"
    }
}

/// verifier_corpus.json: (model_answer, ground_truth, verdict) triples where
/// verdict is the book's grade_answer output.
struct VerifierCorpusEntry: Codable {
    var modelAnswer: String
    var groundTruth: String
    var verdict: Bool

    enum CodingKeys: String, CodingKey {
        case modelAnswer = "model_answer"
        case groundTruth = "ground_truth"
        case verdict
    }
}

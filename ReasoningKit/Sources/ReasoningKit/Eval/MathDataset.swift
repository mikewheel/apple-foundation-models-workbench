import Foundation

/// One MATH-500 problem (schema per the book: problem/answer/solution/level/
/// subject/unique_id). MATH is MIT-licensed; bundling is fine (plan §6.8).
public struct MathProblem: Sendable, Codable, Equatable, Identifiable {
    public var problem: String
    public var answer: String
    public var solution: String
    /// Difficulty level 1–5.
    public var level: Int
    public var subject: String
    public var uniqueID: String

    public var id: String { uniqueID }

    enum CodingKeys: String, CodingKey {
        case problem, answer, solution, level, subject
        case uniqueID = "unique_id"
    }

    public init(problem: String, answer: String, solution: String, level: Int, subject: String, uniqueID: String) {
        self.problem = problem
        self.answer = answer
        self.solution = solution
        self.level = level
        self.subject = subject
        self.uniqueID = uniqueID
    }
}

/// Dataset loading. Accepts any schema-conforming JSON (Exercise 3.3);
/// bundled resources are the defaults.
public enum MathDataset {
    /// Loads and schema-validates a JSON array of problems from any URL.
    /// Decoding is the schema check: a record missing any field throws.
    public static func load(from url: URL) throws -> [MathProblem] {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([MathProblem].self, from: data)
    }

    /// The bundled 500-problem MATH-500 test set. Throws
    /// `.resourceMissing("math500_test.json")` only if the package resource
    /// is genuinely absent (see tools/record_fixtures.py).
    public static func math500() throws -> [MathProblem] {
        try loadBundled("math500_test")
    }

    /// The 25-problem dev subset, stratified 5 per level 1–5 with fixed
    /// unique_ids (plan §3). All on-device accuracy work defaults to this;
    /// full MATH-500 runs are `.heavy` overnight jobs.
    public static func dev25() throws -> [MathProblem] {
        try loadBundled("dev25")
    }

    private static func loadBundled(_ name: String) throws -> [MathProblem] {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw ReasoningKitError.resourceMissing("\(name).json — bundle it as a ReasoningKit resource; see tools/record_fixtures.py")
        }
        return try load(from: url)
    }
}

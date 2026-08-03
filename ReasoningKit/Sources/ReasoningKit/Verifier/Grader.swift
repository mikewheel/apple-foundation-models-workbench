import Foundation

/// Book §3.7 `grade_answer` (Listing 3.10): the verifier used by everything
/// downstream — chapter 3 evals, chapter 4 votes, chapter 5 scorers, and the
/// chapter 6 reward function are all this one predicate.
///
/// Two-stage, mirroring the book:
///   1. Normalize both sides (`Normalization.normalizeText`).
///   2. Split tuple-likes into parts (book `split_into_parts`, Listing 3.9):
///      empty text yields no parts and can never grade true; any empty item
///      keeps the whole text as a single part. Part counts must match; each
///      part passes exact string equality first (book `equality_check`),
///      else the `MathExpr` equivalence check, which returns "not equivalent"
///      for anything it cannot parse.
///
/// Must be total and bounded: garbage in, verdict out, never a crash or hang.
public enum Grader {
    public static func gradeAnswer(modelAnswer: String, groundTruth: String) throws -> Bool {
        let truthParts = splitIntoParts(try Normalization.normalizeText(groundTruth))
        let answerParts = splitIntoParts(try Normalization.normalizeText(modelAnswer))
        guard !truthParts.isEmpty, !answerParts.isEmpty,
              truthParts.count == answerParts.count
        else { return false }
        for (truth, answer) in zip(truthParts, answerParts) {
            guard try equalityCheck(truth, answer) else { return false }
        }
        return true
    }

    /// Book Listing 3.9 `split_into_parts`: "(a, b)" / "[a, b]" splits on
    /// commas with whitespace stripped; empty text → no parts; a tuple-like
    /// with any empty item stays one part; anything else is one part.
    static func splitIntoParts(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        guard text.count >= 2,
              let first = text.first, "([".contains(first),
              let last = text.last, ")]".contains(last)
        else { return [text] }
        let inner = String(text.dropFirst().dropLast())
        guard inner.contains(",") else { return [text] }
        let items = inner
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard items.allSatisfy({ !$0.isEmpty }) else { return [text] }
        return items
    }

    /// Book `equality_check`: exact string equality wins; otherwise both
    /// sides must parse and compare equivalent. A parse failure on either
    /// side is "not equal" (the sympy `parse → None` path).
    static func equalityCheck(_ truth: String, _ answer: String) throws -> Bool {
        if truth == answer { return true }
        guard let truthExpr = try MathExpr.parse(truth),
              let answerExpr = try MathExpr.parse(answer)
        else { return false }
        return try truthExpr.isEquivalent(to: answerExpr)
    }
}

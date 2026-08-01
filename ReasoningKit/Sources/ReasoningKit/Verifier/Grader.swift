import Foundation

/// Book §3.7 `grade_answer` (Listing 3.10): the verifier used by everything
/// downstream — chapter 3 evals, chapter 4 votes, chapter 5 scorers, and the
/// chapter 6 reward function are all this one predicate.
///
/// Two-stage, mirroring the book:
///   1. Normalize both sides (`Normalization.normalizeText`); exact string
///      equality wins immediately.
///   2. Otherwise split tuple-likes into parts (book `split_into_parts`,
///      Listing 3.9); part counts must match; each part must pass the
///      equivalence check (`MathExpr`), which returns "not equivalent" for
///      anything it cannot parse.
///
/// Must be total and bounded: garbage in, verdict out, never a crash or hang.
public enum Grader {
    public static func gradeAnswer(modelAnswer: String, groundTruth: String) throws -> Bool {
        throw ReasoningKitError.unimplemented(#function)
    }
}

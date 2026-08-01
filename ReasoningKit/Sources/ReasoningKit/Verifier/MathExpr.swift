import Foundation

/// The Swift replacement for the book's SymPy equivalence check (ch. 3
/// amendment — no SymPy in Swift). A small exact-arithmetic evaluator over
/// the grammar the book's normalizer actually emits:
///
///   integers, decimals, rationals `(a)/(b)`, `sqrt(n)`, `**` powers with
///   integer exponents, unary minus, `+ - * /`, `pi` as a symbol, and tuples
///   like `(3, pi/2)` compared element-wise.
///
/// Arithmetic is exact-rational (arbitrary-precision numerator/denominator);
/// finite decimals rationalize exactly (0.5 == 1/2). Anything outside the
/// grammar parses to nil, mirroring the book's "parser returns None → not
/// equal unless strings matched" behavior, including the >2000-character
/// garbage guard from `sympy_parser` (Listing 3.7: `len(expr) > 2000 → None`).
///
/// The contract is NOT "reimplement SymPy" — it is "agree with the book's
/// grader on realistic inputs", which `verifier_corpus.json` pins (Ch03
/// parity test; target: zero exclusions in DIVERGENCES.md).
public struct MathExpr: Sendable, Equatable {
    /// Inputs longer than this parse to nil (book's garbage guard, §3.6).
    public static let maxParseLength = 2000

    /// Parses one normalized expression; nil when outside the grammar or over
    /// the length guard. Never throws on garbage — boundedness is a test
    /// (Ch03 test 8: 5,000-char input answers in < 50 ms).
    public static func parse(_ text: String) throws -> MathExpr? {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Exact symbolic equality of two parsed expressions (tuples element-wise).
    public func isEquivalent(to other: MathExpr) throws -> Bool {
        throw ReasoningKitError.unimplemented(#function)
    }
}

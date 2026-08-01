import Foundation

/// Fallback behavior when no `\boxed{…}` is present, matching the book's
/// `extract_final_candidate(text, fallback=...)` modes exactly
/// (Listing 3.5, §3.4, printed pp. 69–70):
/// - `numberThenFull` (book `"number_then_full"`, the default): last simple
///   number; otherwise the whole text.
/// - `numberOnly` (book `"number_only"`): last simple number; otherwise `""`.
/// - `none` (book `"none"`): boxed content only; otherwise `""`.
public enum ExtractionFallback: String, Sendable, Codable {
    case numberThenFull = "number_then_full"
    case numberOnly = "number_only"
    case none = "none"
}

/// Book §3.4: pull the final short answer out of a model response.
///
/// Contract transcribed from Listing 3.4/3.5 (R6):
/// - Last `\boxed{…}` wins (`rfind`); nested braces are depth-counted;
///   unbalanced braces or a missing `{` after `\boxed` → no box.
/// - Boxed content is `.strip().strip("$ ")` — strips whitespace and `$` but
///   NOT punctuation: `\boxed{ 14/3. }` → `"14/3."`.
/// - The "last number" regex is exactly
///   `-?(?:\d+/\d+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)`
///   (fractions, decimals, scientific notation) and runs over the *original*
///   text; last match wins.
/// - Empty/falsy input → `""`.
public enum AnswerExtraction {
    /// The book's `RE_NUMBER` pattern, verbatim.
    public static let numberPattern = #"-?(?:\d+/\d+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"#

    public static func extractFinalCandidate(
        _ text: String,
        fallback: ExtractionFallback = .numberThenFull
    ) throws -> String {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Book Listing 3.4 `get_last_boxed`: content of the last `\boxed{…}`,
    /// or nil when absent/malformed.
    public static func lastBoxed(_ text: String) throws -> String? {
        throw ReasoningKitError.unimplemented(#function)
    }
}

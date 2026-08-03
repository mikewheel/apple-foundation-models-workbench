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

    /// Constant pattern transcribed from the book; cannot fail to compile.
    private static let numberRegex = try! NSRegularExpression(pattern: numberPattern)

    public static func extractFinalCandidate(
        _ text: String,
        fallback: ExtractionFallback = .numberThenFull
    ) throws -> String {
        guard !text.isEmpty else { return "" }

        // Book: `get_last_boxed(text.strip())` then `if boxed:` — the truthy
        // test is on the RAW content, so `\boxed{}` falls through to the
        // fallback while `\boxed{ }` yields "" without falling through.
        let boxed = try lastBoxed(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if let boxed, !boxed.isEmpty {
            return boxed
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "$ "))
        }

        switch fallback {
        case .numberThenFull, .numberOnly:
            // Fallback scans the ORIGINAL (unstripped) text, last match wins;
            // full-text fallback likewise returns the original text.
            let range = NSRange(text.startIndex..., in: text)
            if let last = numberRegex.matches(in: text, range: range).last {
                return (text as NSString).substring(with: last.range)
            }
            return fallback == .numberThenFull ? text : ""
        case .none:
            return ""
        }
    }

    /// Book Listing 3.4 `get_last_boxed`: content of the last `\boxed{…}`,
    /// or nil when absent/malformed.
    public static func lastBoxed(_ text: String) throws -> String? {
        // rfind: only the LAST `\boxed` is considered — if it is malformed,
        // earlier well-formed boxes are NOT retried (book behavior).
        guard let marker = text.range(of: "\\boxed", options: .backwards) else {
            return nil
        }

        // Skip any whitespace after `\boxed`, then require `{`.
        var idx = marker.upperBound
        while idx < text.endIndex, text[idx].isWhitespace {
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex, text[idx] == "{" else { return nil }

        // Depth-counted brace parse; unbalanced → no box.
        idx = text.index(after: idx)
        let contentStart = idx
        var depth = 1
        while idx < text.endIndex, depth > 0 {
            switch text[idx] {
            case "{": depth += 1
            case "}": depth -= 1
            default: break
            }
            idx = text.index(after: idx)
        }
        guard depth == 0 else { return nil }

        return String(text[contentStart..<text.index(before: idx)])
    }
}

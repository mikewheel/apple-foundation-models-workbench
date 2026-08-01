import Foundation

/// Book §3.5 `normalize_text` (Listing 3.6, printed pp. 72–73), transcribed
/// rule-for-rule (R6). The implementation must apply these transformations in
/// exactly this order:
///
///  1. Empty guard: empty input → `""`.
///  2. Strip chat special tokens matching `<\|[^>]+?\|>`, then trim.
///  3. Strip a leading multiple-choice label: `^[A-Za-z]\s*[.:]\s*(.+)$` → keep group 1.
///  4. Remove degree markers, three steps in order:
///     `\^\s*\{\s*\\circ\s*\}` → "", then `\^\s*\\circ` → "", then `°` → "".
///  5. Unwrap `\text{…}` only when the whole string is wrapped.
///  6. Strip inline/display math wrappers `\(` `\)` `\[` `\]`.
///  7. LATEX_FIXES, in list order: `\left`/`\right` (+ trailing space) → "",
///     spacing macros `\,` `\!` `\;` `\:` → "", `\cdot` → `*`, `·`/`×` → `*`,
///     `\^\circ` → "", `\dfrac` → `\frac`, `\tfrac` → `\frac`, `°` → "".
///  8. Unicode superscripts: `x²` → `x**2` when attached to a base
///     (`[0-9A-Za-z)\]}]` followed by superscript run), then a bare pass that
///     converts any remaining stray superscripts *without* inserting `**`.
///     Map: ⁰¹²³⁴⁵⁶⁷⁸⁹ → digits, ⁺ → +, ⁻ → -, ⁽ → (, ⁾ → ).
///  9. Percent/dollar cleanup: `\%` → `%`, then remove all `$`, then all `%`
///     (so `50\%` → `50`).
/// 10. `\sqrt{a}` → `sqrt(a)` (braced form first, then spaced `\sqrt a`).
/// 11. `\frac{a}{b}` → `(a)/(b)` (braced form first, then spaced `\frac a b`).
/// 12. `^` → `**`.
/// 13. Mixed numbers: digit + space + fraction → `+` (e.g. `1 2/3` → `1+2/3`).
/// 14. Thousands separators: `(?<=\d),(?=\d\d\d(\D|$))` → "" (`1,234` → `1234`).
/// 15. Strip all `{` and `}`, trim, lowercase.
/// 16. Spec refinement beyond the book (pinned by `normalizeFractionForms`,
///     CH03 brief item 4): a whole-string bare fraction canonicalizes to the
///     `\frac` output form — `14/3` → `(14)/(3)` — so every fraction spelling
///     collapses to one key. The book leaves `14/3` as-is; verdict-level
///     behavior is unchanged because both grader sides normalize identically
///     and the parts still compare equivalent.
public enum Normalization {
    public static func normalizeText(_ text: String) throws -> String {
        guard !text.isEmpty else { return "" }

        // 2. Chat special tokens (book RE_SPECIAL), then trim.
        var s = specialToken.sub(in: text, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 3. Leading multiple-choice label ("c. 3" → "3", "b: 2" → "2").
        if let rest = mcLabel.firstGroup(in: s) {
            s = rest
        }

        // 4. Degree markers, three steps in order.
        s = degreeBraced.sub(in: s, with: "")
        s = degreeBare.sub(in: s, with: "")
        s = s.replacingOccurrences(of: "°", with: "")

        // 5. Unwrap \text{…} when it wraps the whole string (lazy body, both
        //    anchors — the trailing `\}$` forces the lazy run to the end).
        if let inner = textWrap.firstGroup(in: s) {
            s = inner
        }

        // 6. Inline/display math wrappers \( \) \[ \].
        s = mathWrappers.sub(in: s, with: "")

        // 7. LATEX_FIXES, in list order.
        for (pattern, template) in latexFixes {
            s = pattern.sub(in: s, with: template)
        }

        // 8. Superscripts: the attached pass inserts `**` after the base; the
        //    bare pass maps leftovers (including ⁽ ⁾, absent from the attached
        //    pass's run class) with no `**`.
        s = attachedSuperscripts.replaceMatches(in: s) { groups in
            groups[0] + "**" + mapSuperscripts(groups[1])
        }
        s = mapSuperscripts(s)

        // 9. Percent/dollar cleanup.
        s = s.replacingOccurrences(of: #"\%"#, with: "%")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "%", with: "")

        // 10. Roots: braced form first, then spaced.
        s = sqrtBraced.sub(in: s, with: "sqrt($1)")
        s = sqrtSpaced.sub(in: s, with: "sqrt($1)")

        // 11. Fractions: braced form first, then spaced.
        s = fracBraced.sub(in: s, with: "($1)/($2)")
        s = fracSpaced.sub(in: s, with: "($1)/($2)")

        // 12. Exponent.
        s = s.replacingOccurrences(of: "^", with: "**")

        // 13. Mixed numbers (lookbehind keeps the leading integer in place).
        s = mixedNumber.sub(in: s, with: "+$1")

        // 14. Thousands separators (lookbehind/lookahead: the comma must sit
        //     between a digit and exactly a 3-digit group).
        s = thousands.sub(in: s, with: "")

        // 15. Strip braces, trim, lowercase.
        s = s.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        // 16. Whole-string bare fraction → canonical (a)/(b) (see doc above).
        s = bareFraction.sub(in: s, with: "($1)/($2)")

        return s
    }

    // MARK: - Book patterns (compiled once; NSRegularExpression is immutable
    // and thread-safe). All patterns are compile-time constants transcribed
    // from ch03.py, so `try!` cannot fire.

    private static let specialToken = try! NSRegularExpression(pattern: #"<\|[^>]+?\|>"#)
    private static let mcLabel = try! NSRegularExpression(pattern: #"^[A-Za-z]\s*[.:]\s*(.+)$"#)
    private static let degreeBraced = try! NSRegularExpression(pattern: #"\^\s*\{\s*\\circ\s*\}"#)
    private static let degreeBare = try! NSRegularExpression(pattern: #"\^\s*\\circ"#)
    private static let textWrap = try! NSRegularExpression(pattern: #"^\\text\{(.+?)\}$"#)
    private static let mathWrappers = try! NSRegularExpression(pattern: #"\\\(|\\\)|\\\[|\\\]"#)
    private static let attachedSuperscripts =
        try! NSRegularExpression(pattern: #"([0-9A-Za-z\)\]\}])([⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻]+)"#)
    private static let sqrtBraced = try! NSRegularExpression(pattern: #"\\sqrt\s*\{([^}]*)\}"#)
    private static let sqrtSpaced = try! NSRegularExpression(pattern: #"\\sqrt\s+([^\\\s{}]+)"#)
    private static let fracBraced =
        try! NSRegularExpression(pattern: #"\\frac\s*\{([^{}]+)\}\s*\{([^{}]+)\}"#)
    private static let fracSpaced =
        try! NSRegularExpression(pattern: #"\\frac\s+([^\s{}]+)\s+([^\s{}]+)"#)
    private static let mixedNumber = try! NSRegularExpression(pattern: #"(?<=\d)\s+(\d+/\d+)"#)
    private static let thousands = try! NSRegularExpression(pattern: #"(?<=\d),(?=\d\d\d(\D|$))"#)
    private static let bareFraction = try! NSRegularExpression(pattern: #"^(\d+)/(\d+)$"#)

    /// The book's LATEX_FIXES list, verbatim and in order. Templates escape
    /// `\` per NSRegularExpression rules (`\\frac` emits `\frac`).
    private static let latexFixes: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: #"\\left\s*"#), ""),
        (try! NSRegularExpression(pattern: #"\\right\s*"#), ""),
        (try! NSRegularExpression(pattern: #"\\,|\\!|\\;|\\:"#), ""),
        (try! NSRegularExpression(pattern: #"\\cdot"#), "*"),
        (try! NSRegularExpression(pattern: "\u{00B7}|\u{00D7}"), "*"),
        (try! NSRegularExpression(pattern: #"\\\^\\circ"#), ""),
        (try! NSRegularExpression(pattern: #"\\dfrac"#), #"\\frac"#),
        (try! NSRegularExpression(pattern: #"\\tfrac"#), #"\\frac"#),
        (try! NSRegularExpression(pattern: "°"), ""),
    ]

    /// The book's SUPERSCRIPT_MAP, verbatim.
    private static let superscriptMap: [Character: Character] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4",
        "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9",
        "⁺": "+", "⁻": "-", "⁽": "(", "⁾": ")",
    ]

    private static func mapSuperscripts(_ s: String) -> String {
        String(s.map { superscriptMap[$0] ?? $0 })
    }
}

/// Small NSRegularExpression conveniences private to normalization; the
/// closure-based replace mirrors Python's `re.sub(pattern, lambda m: …)`.
private extension NSRegularExpression {
    func sub(in s: String, with template: String) -> String {
        stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// Group 1 of an anchored match, or nil when the pattern does not match.
    func firstGroup(in s: String) -> String? {
        let ns = s as NSString
        guard let m = firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// Replace every match with `transform(capture groups)`, scanning the
    /// original string once, left to right (Python `re.sub` semantics).
    func replaceMatches(in s: String, transform: ([String]) -> String) -> String {
        let ns = s as NSString
        let all = matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !all.isEmpty else { return s }
        var result = ""
        var cursor = 0
        for m in all {
            result += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let groups = (1..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            result += transform(groups)
            cursor = m.range.location + m.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }
}

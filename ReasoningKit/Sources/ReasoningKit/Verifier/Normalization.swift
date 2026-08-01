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
public enum Normalization {
    public static func normalizeText(_ text: String) throws -> String {
        throw ReasoningKitError.unimplemented(#function)
    }
}

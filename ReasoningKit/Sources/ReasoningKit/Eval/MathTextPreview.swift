import Foundation

/// Turns LaTeX-ish source into compact, readable plain text for list rows and
/// other places too small (or too numerous) to run a real typesetter.
///
/// **Display only.** This is a lossy, human-facing approximation: it drops
/// delimiters, flattens fractions, and gives up on anything exotic. Nothing
/// that decides a verdict may go through here — `Normalization` and `Grader`
/// are the canonical path for that, and they are pinned against the book's
/// own implementation.
public enum MathTextPreview {
    /// Compact single-line rendering, truncated on a word boundary.
    public static func plainText(_ source: String, maxLength: Int = 200) -> String {
        var text = source

        // Asymptote diagram blocks are pages of vector code with nothing to
        // read; the detail view marks them the same way.
        text = replace(text, pattern: #"\[asy\][\s\S]*?\[/asy\]"#, with: "⟨diagram⟩")

        // Escaped punctuation must survive the passes that strip the very
        // characters it escapes ($ delimiters, { } groups), so it rides
        // through as sentinels and comes back at the end.
        for (escape, sentinel) in Self.escapedPunctuation {
            text = text.replacingOccurrences(of: escape, with: sentinel)
        }

        // Math delimiters carry no meaning once we stop typesetting.
        text = replace(text, pattern: #"\$\$|\$"#, with: "")
        text = replace(text, pattern: #"\\\(|\\\)|\\\[|\\\]"#, with: "")

        // Degrees before the general symbol pass, or "^" is left stranded in
        // front of the ° it belongs to.
        text = replace(text, pattern: #"\^\s*\{\s*\\circ\s*\}"#, with: "°")
        text = replace(text, pattern: #"\^\s*\\circ"#, with: "°")

        // Matrices and other environments are unreadable inline; name them.
        text = replaceRepeatedly(
            text,
            pattern: #"\\begin\s*\{[a-zA-Z*]*matrix\}[\s\S]*?\\end\s*\{[a-zA-Z*]*matrix\}"#,
            with: "⟨matrix⟩")
        text = replace(text, pattern: #"\\(begin|end)\s*\{[^{}]*\}"#, with: " ")

        // Sizing and spacing macros.
        text = replace(text, pattern: #"\\left|\\right|\\!|\\,|\\;|\\:|\\quad|\\qquad|\\displaystyle"#, with: "")
        text = replace(text, pattern: #"\\\\"#, with: " ")

        // Wrappers whose content is the whole point.
        for wrapper in ["text", "mathrm", "mathbf", "mathit", "boxed", "mbox", "operatorname"] {
            text = replaceRepeatedly(text, pattern: #"\\\#(wrapper)\s*\{([^{}]*)\}"#, with: "$1")
        }

        // Roots, fractions and braced scripts nest in any order, so they run
        // as one loop until nothing changes: whichever construct is innermost
        // loses its braces first, which unblocks the one enclosing it.
        for _ in 0..<8 {
            let before = text

            // Indexed roots use the real radical where one exists and a
            // superscript index otherwise — "16\sqrt[3]{x}" must not collapse
            // into "163√(x)", which reads as the number 163.
            text = replaceMatches(text, pattern: #"\\sqrt\s*\[([^\]]*)\]\s*\{([^{}]*)\}"#) { groups in
                "\(radicalSign(index: groups[0]))(\(groups[1]))"
            }
            text = replaceRepeatedly(text, pattern: #"\\sqrt\s*\{([^{}]*)\}"#, with: "√($1)")
            text = replace(text, pattern: #"\\sqrt\s+(\w+)"#, with: "√$1")

            text = replace(text, pattern: #"\\[dt]frac"#, with: #"\\frac"#)
            text = replaceMatches(text, pattern: #"\\frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}"#) { groups in
                "\(parenthesizeIfCompound(groups[0]))/\(parenthesizeIfCompound(groups[1]))"
            }
            // TeX also allows single-token arguments: "\frac 13" is 1/3.
            text = replaceMatches(text, pattern: #"\\frac\s*([0-9A-Za-z])\s*([0-9A-Za-z])"#) { groups in
                "\(groups[0])/\(groups[1])"
            }

            text = replaceMatches(text, pattern: #"\^\s*\{([^{}]*)\}"#) { superscript($0[0]) ?? "^(\($0[0]))" }
            text = replaceMatches(text, pattern: #"_\s*\{([^{}]*)\}"#) { subscriptText($0[0]) ?? "_(\($0[0]))" }

            if text == before { break }
        }

        // Symbols people actually read.
        for (command, symbol) in symbols {
            text = replace(text, pattern: #"\\\#(command)(?![A-Za-z])"#, with: symbol)
        }

        // Bare exponents and indices (the braced forms resolved earlier).
        text = replaceMatches(text, pattern: #"\^\s*([0-9A-Za-z+\-])"#) { superscript($0[0]) ?? "^\($0[0])" }
        text = replaceMatches(text, pattern: #"_\s*([0-9A-Za-z])"#) { subscriptText($0[0]) ?? "_\($0[0])" }

        // An escaped space is just a space; any other stray escape keeps its
        // character.
        text = replace(text, pattern: #"\\\s"#, with: " ")
        text = replace(text, pattern: #"\\([^A-Za-z])"#, with: "$1")

        // Anything still backslashed is a command we don't render (\sin, \log);
        // keep its name rather than leaving a stray backslash.
        text = replace(text, pattern: #"\\([A-Za-z]+)"#, with: "$1")

        // Grouping braces go; the escaped ones come back as real characters.
        text = text.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
        for (escape, sentinel) in Self.escapedPunctuation {
            text = text.replacingOccurrences(of: sentinel, with: String(escape.dropFirst()))
        }

        // Collapse the whitespace the substitutions left behind.
        text = replace(text, pattern: #"\s+"#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return truncate(text, to: maxLength)
    }

    // MARK: - Pieces

    /// LaTeX escapes whose character would otherwise be destroyed by a later
    /// pass. Sentinels are private-use scalars, so they can't collide with
    /// problem text.
    private static let escapedPunctuation: [(String, String)] = [
        (#"\{"#, "\u{E000}"), (#"\}"#, "\u{E001}"), (#"\$"#, "\u{E002}"),
        (#"\%"#, "\u{E003}"), (#"\&"#, "\u{E004}"), (#"\_"#, "\u{E005}"),
        (#"\|"#, "\u{E006}"), ("\\#", "\u{E007}"),
    ]

    private static let symbols: [(String, String)] = [
        ("times", "×"), ("cdot", "·"), ("div", "÷"), ("pm", "±"), ("mp", "∓"),
        ("leq", "≤"), ("le", "≤"), ("geq", "≥"), ("ge", "≥"), ("neq", "≠"), ("ne", "≠"),
        ("approx", "≈"), ("equiv", "≡"), ("sim", "∼"), ("propto", "∝"),
        ("infty", "∞"), ("circ", "°"), ("degree", "°"), ("angle", "∠"),
        ("pi", "π"), ("theta", "θ"), ("alpha", "α"), ("beta", "β"), ("gamma", "γ"),
        ("delta", "δ"), ("epsilon", "ε"), ("lambda", "λ"), ("mu", "μ"), ("sigma", "σ"),
        ("omega", "ω"), ("phi", "φ"), ("rho", "ρ"), ("tau", "τ"),
        ("Delta", "Δ"), ("Omega", "Ω"), ("Sigma", "Σ"), ("Pi", "Π"),
        ("sum", "Σ"), ("prod", "Π"), ("int", "∫"), ("partial", "∂"), ("nabla", "∇"),
        ("in", "∈"), ("notin", "∉"), ("subset", "⊂"), ("cup", "∪"), ("cap", "∩"),
        ("emptyset", "∅"), ("forall", "∀"), ("exists", "∃"),
        ("rightarrow", "→"), ("to", "→"), ("leftarrow", "←"), ("Rightarrow", "⇒"),
        ("ldots", "…"), ("dots", "…"), ("cdots", "⋯"),
        ("overline", ""), ("vec", ""), ("hat", ""),
    ]

    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "n": "ⁿ", "i": "ⁱ",
        "x": "ˣ", "y": "ʸ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ",
        "k": "ᵏ", "m": "ᵐ", "p": "ᵖ", "t": "ᵗ",
    ]

    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "n": "ₙ", "i": "ᵢ",
    ]

    /// The radical for a root index: real glyphs for square/cube/fourth,
    /// otherwise a superscript index. Never a bare digit, which would run
    /// together with whatever precedes it.
    private static func radicalSign(index: String) -> String {
        switch index.trimmingCharacters(in: .whitespaces) {
        case "", "2": return "√"
        case "3": return "∛"
        case "4": return "∜"
        case let other: return (superscript(other) ?? other) + "√"
        }
    }

    /// Wraps a fraction side in parentheses when it isn't a single term, so
    /// the flattened form still means what the source meant.
    private static func parenthesizeIfCompound(_ side: String) -> String {
        let trimmed = side.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return trimmed }
        let needsParens = trimmed.contains(where: { " +-*/±×÷".contains($0) })
        // A leading minus on an otherwise simple term doesn't need them.
        if needsParens, trimmed.dropFirst().contains(where: { " +-*/±×÷".contains($0) }) || !trimmed.hasPrefix("-") {
            return "(\(trimmed))"
        }
        return trimmed
    }

    private static func superscript(_ s: String) -> String? {
        map(s, through: superscripts)
    }

    private static func subscriptText(_ s: String) -> String? {
        map(s, through: subscripts)
    }

    private static func map(_ s: String, through table: [Character: Character]) -> String? {
        guard !s.isEmpty else { return nil }
        var out = ""
        for ch in s {
            guard let mapped = table[ch] else { return nil }
            out.append(mapped)
        }
        return out
    }

    /// Cuts at a word boundary so a row never ends mid-token.
    static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let clipped = text.prefix(limit)
        if let lastSpace = clipped.lastIndex(of: " "), clipped.distance(from: clipped.startIndex, to: lastSpace) > limit / 2 {
            return clipped[..<lastSpace] + "…"
        }
        return clipped + "…"
    }

    // MARK: - Regex helpers

    private static func replace(_ s: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// Re-applies until stable, so nested constructs unwind from the inside.
    private static func replaceRepeatedly(_ s: String, pattern: String, with template: String) -> String {
        var current = s
        for _ in 0..<6 {
            let next = replace(current, pattern: pattern, with: template)
            if next == current { break }
            current = next
        }
        return current
    }

    private static func replaceMatches(
        _ s: String, pattern: String, transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            var groups: [String] = []
            for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
                groups.append(ns.substring(with: match.range(at: i)))
            }
            out += transform(groups)
            last = match.range.location + match.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}

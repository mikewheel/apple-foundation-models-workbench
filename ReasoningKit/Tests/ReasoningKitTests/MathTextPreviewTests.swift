import Foundation
import Testing
@testable import ReasoningKit

/// The list-row LaTeX prettifier. Its only contract is readability, so these
/// tests pin the shapes that actually appear in MATH-500 problem statements —
/// and the boundary that matters most: it is display-only and must never be
/// mistaken for the grader's normalization.
@Suite("Math text preview (display only)")
struct MathTextPreviewTests {

    @Test(.tags(.unit))
    func stripsMathDelimitersAndSizingMacros() {
        #expect(MathTextPreview.plainText("If $2^8=4^x$, what is $x$?") == "If 2⁸=4ˣ, what is x?")
        #expect(MathTextPreview.plainText(#"\left( 3 \right)"#) == "( 3 )")
        #expect(!MathTextPreview.plainText(#"$\displaystyle x$"#).contains("displaystyle"))
    }

    @Test(.tags(.unit))
    func flattensFractionsAndRoots() {
        #expect(MathTextPreview.plainText(#"$\frac{14}{3}$"#) == "14/3")
        #expect(MathTextPreview.plainText(#"$\frac{a+b}{2}$"#) == "(a+b)/2",
                "a compound numerator keeps its parentheses or the meaning changes")
        #expect(MathTextPreview.plainText(#"$\dfrac{1}{2}$"#) == "1/2")
        #expect(MathTextPreview.plainText(#"$\sqrt{2}$"#) == "√(2)")
        #expect(MathTextPreview.plainText(#"$\sqrt[3]{8}$"#) == "∛(8)")
        #expect(MathTextPreview.plainText(#"$16\sqrt[3]{a^2}$"#) == "16∛(a²)",
                "an index must never glue to the number before it (\"163√\")")
        #expect(MathTextPreview.plainText(#"$\frac 13$"#) == "1/3",
                "TeX single-token fraction arguments")
    }

    @Test(.tags(.unit))
    func rendersCommonSymbolsAndScripts() {
        #expect(MathTextPreview.plainText(#"$\pi r^2$"#) == "π r²")
        #expect(MathTextPreview.plainText(#"$45^\circ$"#) == "45°")
        #expect(MathTextPreview.plainText(#"$a \le b \times c$"#) == "a ≤ b × c")
        #expect(MathTextPreview.plainText(#"$x_1 + x_2$"#) == "x₁ + x₂")
    }

    /// Escaped punctuation is everywhere in MATH-500 ("2\\%", "\\$20{,}000",
    /// "\\|v\\|") and used to leak raw backslashes into every row.
    @Test(.tags(.unit))
    func keepsEscapedPunctuationWithoutBackslashes() {
        #expect(MathTextPreview.plainText(#"is 2\% of a person's"#) == "is 2% of a person's")
        #expect(MathTextPreview.plainText(#"costs \$20 each"#) == "costs $20 each")
        #expect(MathTextPreview.plainText(#"$\|a\| = 2$"#) == "|a| = 2")
        #expect(MathTextPreview.plainText(#"the set $\{1,2,3\}$"#) == "the set {1,2,3}",
                "escaped braces survive the brace strip — sets need them")
    }

    /// An inline matrix is noise in a one-line summary.
    @Test(.tags(.unit))
    func namesMatricesInsteadOfInliningThem() {
        let source = #"$\begin{pmatrix} 2 & 3 \\ 0 & -2 \end{pmatrix}$ acts on v"#
        let preview = MathTextPreview.plainText(source)
        #expect(preview.contains("⟨matrix⟩"))
        #expect(!preview.contains("pmatrix"))
    }

    @Test(.tags(.unit))
    func unwrapsTextAndBoxedContent() {
        #expect(MathTextPreview.plainText(#"\text{east}"#) == "east")
        #expect(MathTextPreview.plainText(#"$\boxed{42}$"#) == "42")
    }

    /// The worst offender in MATH-500: pages of Asymptote vector code that
    /// would otherwise fill the row with noise.
    @Test(.tags(.unit))
    func collapsesAsymptoteDiagrams() {
        let source = "Find the area.\n[asy]\ndraw((0,0)--(1,0));\nlabel(\"$x$\",(0,0));\n[/asy]\nGive it in terms of $\\pi$."
        let preview = MathTextPreview.plainText(source)
        #expect(preview.contains("⟨diagram⟩"))
        #expect(!preview.contains("draw("))
        #expect(preview.hasSuffix("in terms of π."))
    }

    /// Swept over all 500 MATH-500 statements: no row may leak raw LaTeX.
    ///
    /// Note what is deliberately NOT banned. `$` and `{}` survive when they
    /// were escaped in the source — `\$20{,}000` is a currency amount and
    /// `\{1,2,3\}` is a set, and stripping either would read worse. The real
    /// invariants are that no command escapes intact and no internal sentinel
    /// leaks into the UI.
    @Test(.tags(.unit))
    func leavesNoRawLatexArtifacts() throws {
        let problems = try MathDataset.math500()
        let sentinels = (0xE000...0xE007).compactMap { Unicode.Scalar($0).map(Character.init) }
        for problem in problems {
            let preview = MathTextPreview.plainText(problem.problem)
            #expect(!preview.contains("\\"), "backslash left in: \(preview)")
            #expect(!preview.contains("[asy]"), "asymptote left in: \(preview)")
            #expect(!preview.contains("\\begin"), "environment left in: \(preview)")
            for sentinel in sentinels {
                #expect(!preview.contains(sentinel), "sentinel leaked in: \(preview)")
            }
        }
    }

    /// The mirror of the sweep: a statement that is *all* markup must come out
    /// clean, with the delimiters gone.
    @Test(.tags(.unit))
    func rendersAHeavilyMarkedUpStatement() {
        let source = #"Let $f(x) = \frac{x^2 + 1}{\sqrt{x}}$ for $x > 0$. Find $f'(4)$ in terms of $\pi$."#
        let preview = MathTextPreview.plainText(source)
        #expect(preview == "Let f(x) = (x² + 1)/√(x) for x > 0. Find f'(4) in terms of π.",
                "got: \(preview)")
        #expect(!preview.contains("$"))
    }

    @Test(.tags(.unit))
    func truncatesOnWordBoundary() {
        let long = String(repeating: "alpha beta ", count: 40)
        let preview = MathTextPreview.plainText(long, maxLength: 50)
        #expect(preview.count <= 51, "respects the limit (plus the ellipsis)")
        #expect(preview.hasSuffix("…"))
        #expect(!preview.contains("alph…"), "cuts between words, not mid-token")
    }

    /// Guardrail: this is presentation, not semantics. If someone ever wires
    /// it into grading, the verdicts would silently change.
    @Test(.tags(.unit))
    func isNotAGraderNormalizer() throws {
        // The grader canonicalizes to (14)/(3); the preview aims at legibility.
        #expect(try Normalization.normalizeText("14/3") == "(14)/(3)")
        #expect(MathTextPreview.plainText("14/3") == "14/3")
    }
}

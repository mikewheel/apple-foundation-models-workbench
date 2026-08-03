import SwiftUI
import WebKit

/// Renders mixed prose + LaTeX with the bundled KaTeX (fonts inlined into the
/// CSS, so nothing depends on bundle folder layout and nothing touches the
/// network). Content is built as sections of (title, body-with-$math$).
struct MathSection: Equatable {
    /// How a section is presented. The two arms are the whole point of this
    /// screen, so they get colour-coded, collapsible cards; the reference
    /// material stays plain so it never competes with them.
    enum Kind: Equatable {
        case plain          // the problem statement
        case expected       // the ground-truth answer
        case baseline       // out-of-the-box arm
        case enhanced       // enhanced arm
        case note           // status message (pending / running)

        var cssClass: String {
            switch self {
            case .plain: return "plain"
            case .expected: return "expected"
            case .baseline: return "arm baseline"
            case .enhanced: return "arm enhanced"
            case .note: return "note"
            }
        }

        /// Only the two arms collapse — you fold one away to study the other.
        var isCollapsible: Bool {
            self == .baseline || self == .enhanced
        }
    }

    var title: String
    var kind: Kind = .plain
    var badge: String?
    var badgeColor: Color = .secondary
    var body: String
    /// The answer the grader read out of the response — the value you actually
    /// compare between arms, so it gets its own line rather than a footnote.
    var extractedAnswer: String?
    /// Monospaced supplementary lines (the enhanced arm's pipeline trace).
    var footnotes: [String] = []
}

struct MathWebView: UIViewRepresentable {
    var sections: [MathSection]

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        // Building the page inlines the whole KaTeX bundle (~650 KB), so
        // compare the cheap inputs rather than the rendered output — this view
        // is now reachable during a live run, where updates are frequent.
        guard context.coordinator.lastSections != sections else { return }
        context.coordinator.lastSections = sections
        view.loadHTMLString(Self.page(sections: sections), baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastSections: [MathSection]?
    }

    // MARK: - HTML assembly

    /// KaTeX assets, loaded once. Resource lookup tolerates both preserved
    /// and flattened bundle layouts.
    private static let katexCSS = load("katex.min", ext: "css")
    private static let katexJS = load("katex.min", ext: "js")
    private static let autoRenderJS = load("auto-render.min", ext: "js")

    private static func load(_ name: String, ext: String) -> String {
        let url = Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "katex")
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources/katex")
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("KaTeX resource \(name).\(ext) missing from bundle")
            return ""
        }
        return text
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// MATH problems occasionally embed Asymptote diagrams; KaTeX cannot draw
    /// them, so they collapse to a labeled placeholder instead of a wall of
    /// vector code.
    private static func stripAsymptote(_ s: String) -> String {
        var text = s
        while let start = text.range(of: "[asy]"), let end = text.range(of: "[/asy]") {
            guard start.lowerBound < end.upperBound else { break }
            text.replaceSubrange(start.lowerBound..<end.upperBound, with: "⟨diagram omitted⟩")
        }
        return text
    }

    static func page(sections: [MathSection]) -> String {
        let body = sections.map { section in
            let badge = section.badge.map {
                "<span class=\"badge\" style=\"background:\(cssColor(section.badgeColor))\">\(escapeHTML($0))</span>"
            } ?? ""
            let answer = section.extractedAnswer.map {
                "<div class=\"answer\"><span class=\"answer-label\">answer read</span>"
                + "<code>\(escapeHTML($0.isEmpty ? "— none found —" : $0))</code></div>"
            } ?? ""
            let notes = section.footnotes.isEmpty ? "" :
                "<div class=\"trace\">"
                + section.footnotes.map { "<div>· \(escapeHTML($0))</div>" }.joined()
                + "</div>"
            let content = "<div class=\"content\">\(escapeHTML(stripAsymptote(section.body)))</div>"

            if section.kind.isCollapsible {
                // <details> gives collapse/expand with no JavaScript, and the
                // math inside still renders while hidden.
                return """
                <details class="card \(section.kind.cssClass)" open>
                  <summary>
                    <span class="title">\(escapeHTML(section.title))</span>
                    \(badge)
                    <span class="chev">›</span>
                  </summary>
                  <div class="cardbody">\(answer)\(content)\(notes)</div>
                </details>
                """
            }
            return """
            <section class="\(section.kind.cssClass)">
              <h2>\(escapeHTML(section.title))\(badge)</h2>
              \(content)\(notes)
            </section>
            """
        }.joined(separator: "\n")

        return """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>\(katexCSS)</style>
        <style>
        :root { color-scheme: light dark; }
        body {
          font: -apple-system-body; font-family: -apple-system, sans-serif;
          margin: 0; padding: 12px 16px 40px;
          color: light-dark(#1c1c1e, #f2f2f7); background: transparent;
        }
        section { margin-bottom: 18px; }
        h2 {
          font-size: 13px; text-transform: uppercase; letter-spacing: 0.06em;
          color: light-dark(#6e6e73, #98989d); margin: 0 0 6px;
        }
        .content {
          font-size: 16px; line-height: 1.5; overflow-x: auto;
          white-space: pre-wrap; word-break: break-word;
        }

        /* The expected answer is the reference both arms are measured against. */
        section.expected .content {
          background: light-dark(#fffbe6, #2a2410);
          border: 1px solid light-dark(#f0e0a0, #4a3f14);
          border-radius: 10px; padding: 10px 12px; font-size: 17px;
        }

        /* Each arm is a card: a colour bar and tint for identity, a badge for
           the verdict. Identity and judgement stay visually separate. */
        .card {
          margin: 0 0 16px; border-radius: 14px; overflow: hidden;
          border: 1px solid light-dark(rgba(0,0,0,.08), rgba(255,255,255,.10));
          border-left-width: 5px; border-left-style: solid;
        }
        .card.baseline {
          border-left-color: #8e8e93;
          background: light-dark(#f7f7f9, #1b1b1e);
        }
        .card.enhanced {
          border-left-color: #34c759;
          background: light-dark(#f1faf3, #14201a);
        }
        .card > summary {
          display: flex; align-items: center; gap: 8px;
          padding: 11px 14px; cursor: pointer; list-style: none;
          font-size: 13px; text-transform: uppercase; letter-spacing: 0.05em;
          font-weight: 700; color: light-dark(#3c3c43, #d1d1d6);
          -webkit-tap-highlight-color: transparent;
        }
        .card > summary::-webkit-details-marker { display: none; }
        .card .title { flex: 0 1 auto; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .card .chev {
          margin-left: auto; font-size: 20px; line-height: 1;
          color: light-dark(#8e8e93, #98989d);
          transform: rotate(90deg); transition: transform .18s ease;
        }
        .card:not([open]) .chev { transform: rotate(0deg); }
        .card:not([open]) > summary { opacity: .85; }
        .cardbody { padding: 0 14px 14px; }

        .answer {
          display: flex; align-items: baseline; gap: 8px;
          margin: 0 0 10px; padding: 8px 10px; border-radius: 8px;
          background: light-dark(rgba(0,0,0,.045), rgba(255,255,255,.06));
        }
        .answer-label {
          font-size: 10px; text-transform: uppercase; letter-spacing: .06em;
          color: light-dark(#6e6e73, #98989d);
        }
        .answer code {
          font-family: ui-monospace, monospace; font-size: 15px; font-weight: 600;
          word-break: break-all;
        }

        .badge {
          font-size: 11px; color: white; border-radius: 8px;
          padding: 2px 8px; vertical-align: 1px; flex: none;
          text-transform: none; letter-spacing: 0; font-weight: 600;
        }
        .trace {
          margin-top: 10px; font-family: ui-monospace, monospace; font-size: 12px;
          color: light-dark(#6e6e73, #98989d);
        }
        .katex { font-size: 1.05em; }
        .katex-display { overflow-x: auto; overflow-y: hidden; padding: 2px 0; }
        </style>
        </head><body>
        \(body)
        <script>\(katexJS)</script>
        <script>\(autoRenderJS)</script>
        <script>
        renderMathInElement(document.body, {
          delimiters: [
            {left: "$$", right: "$$", display: true},
            {left: "\\\\[", right: "\\\\]", display: true},
            {left: "$", right: "$", display: false},
            {left: "\\\\(", right: "\\\\)", display: false}
          ],
          throwOnError: false
        });
        </script>
        </body></html>
        """
    }

    private static func cssColor(_ color: Color) -> String {
        switch color {
        case .green: return "#34c759"
        case .red: return "#ff3b30"
        case .orange: return "#ff9500"
        default: return "#8e8e93"
        }
    }
}

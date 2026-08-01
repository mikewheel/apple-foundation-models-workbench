import SwiftUI
import WebKit

/// Renders mixed prose + LaTeX with the bundled KaTeX (fonts inlined into the
/// CSS, so nothing depends on bundle folder layout and nothing touches the
/// network). Content is built as sections of (title, body-with-$math$).
struct MathSection: Equatable {
    var title: String
    var badge: String?
    var badgeColor: Color = .secondary
    var body: String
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
            let notes = section.footnotes.isEmpty ? "" :
                "<div class=\"trace\">" +
                section.footnotes.map { "<div>· \(escapeHTML($0))</div>" }.joined() +
                "</div>"
            return """
            <section>
              <h2>\(escapeHTML(section.title))\(badge)</h2>
              <div class="content">\(escapeHTML(stripAsymptote(section.body)))</div>
              \(notes)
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
          margin: 0; padding: 12px 16px 32px;
          color: light-dark(#1c1c1e, #f2f2f7); background: transparent;
        }
        section { margin-bottom: 20px; }
        h2 {
          font-size: 13px; text-transform: uppercase; letter-spacing: 0.06em;
          color: light-dark(#6e6e73, #98989d); margin: 0 0 6px;
        }
        .badge {
          font-size: 11px; color: white; border-radius: 8px;
          padding: 2px 8px; margin-left: 8px; vertical-align: 1px;
          text-transform: none; letter-spacing: 0;
        }
        .content {
          font-size: 16px; line-height: 1.5; overflow-x: auto;
          white-space: pre-wrap; word-break: break-word;
        }
        .trace {
          margin-top: 8px; font-family: ui-monospace, monospace; font-size: 12px;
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

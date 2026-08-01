import SwiftUI
import ReasoningKit

/// One problem, fully typeset: the question, the expected answer, and both
/// arms' actual responses — KaTeX-rendered, verdict-badged, with the enhanced
/// arm's pipeline trace underneath.
struct QuestionDetailView: View {
    let run: ComparisonRun
    let row: ComparisonRow

    private var problem: MathProblem? {
        let all = (try? MathDataset.math500()) ?? []
        return all.first { $0.uniqueID == row.uniqueID }
    }

    var body: some View {
        MathWebView(sections: sections)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(problem.map { "L\($0.level) · \($0.subject)" } ?? row.uniqueID)
            .navigationBarTitleDisplayMode(.inline)
    }

    private var sections: [MathSection] {
        var sections: [MathSection] = []

        if let problem {
            sections.append(MathSection(title: "Problem", body: problem.problem))
            sections.append(MathSection(
                title: "Expected answer",
                body: "$\(problem.answer)$"))
        }

        sections.append(MathSection(
            title: "Out of the box",
            badge: badgeText(row.baseline.verdict),
            badgeColor: badgeColor(row.baseline.verdict),
            body: row.baselineText,
            footnotes: [
                "extracted: \(row.baseline.extractedAnswer.isEmpty ? "—" : row.baseline.extractedAnswer)",
                String(format: "%.1fs · %d chars", row.baseline.latency, row.baseline.responseLength),
            ]))

        sections.append(MathSection(
            title: "Enhanced (\(run.config.summary))",
            badge: badgeText(row.enhanced.verdict),
            badgeColor: badgeColor(row.enhanced.verdict),
            body: row.enhancedText,
            footnotes: ["extracted: \(row.enhanced.extractedAnswer.isEmpty ? "—" : row.enhanced.extractedAnswer)",
                        String(format: "%.1fs · %d chars", row.enhanced.latency, row.enhanced.responseLength)]
                + row.enhancedTrace))

        return sections
    }

    private func badgeText(_ verdict: Verdict) -> String {
        switch verdict {
        case .correct: return "correct"
        case .incorrect: return "incorrect"
        case .refused: return "refused"
        case .error: return "error"
        }
    }

    private func badgeColor(_ verdict: Verdict) -> Color {
        switch verdict {
        case .correct: return .green
        case .incorrect: return .red
        case .refused, .error: return .orange
        }
    }
}

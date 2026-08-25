import SwiftUI
import ReasoningKit

/// Problems keyed by id, loaded once for the app's lifetime. Saved runs store
/// only ids, and both the live run screen and finished-run screens need the
/// text — reloading 500 problems per navigation would be wasteful.
enum ProblemCatalog {
    /// dev25 is a subset of MATH-500, so the full set covers every id.
    static let byID: [String: MathProblem] = {
        let all = (try? MathDataset.math500()) ?? []
        return Dictionary(all.map { ($0.uniqueID, $0) }, uniquingKeysWith: { first, _ in first })
    }()

    static func problem(_ id: String) -> MathProblem? { byID[id] }
}

/// One problem, fully typeset: the question, the expected answer, and both
/// arms' responses when they exist. Used both live (row still nil, or filled
/// in as the run completes it) and for finished runs.
struct ProblemDetailView: View {
    let problem: MathProblem
    /// nil while the problem is pending or in flight.
    let row: ComparisonRow?
    let status: ProblemStatus
    let configSummary: String

    @State private var showingFailureDetail = false

    /// The arms that failed, in display order. Drives both the toolbar button
    /// and the sheet.
    private var failures: [(arm: String, failure: RunFailure)] {
        guard let row else { return [] }
        var out: [(String, RunFailure)] = []
        if let f = row.baseline.failure { out.append(("Out of the box", f)) }
        if let f = row.enhanced.failure { out.append(("Enhanced", f)) }
        return out
    }

    var body: some View {
        MathWebView(sections: sections)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Level \(problem.level) · \(problem.subject)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !failures.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingFailureDetail = true
                        } label: {
                            Label("Failure details", systemImage: "exclamationmark.triangle")
                        }
                    }
                }
            }
            .sheet(isPresented: $showingFailureDetail) {
                NavigationStack {
                    List {
                        ForEach(Array(failures.enumerated()), id: \.offset) { _, entry in
                            Section(entry.arm) {
                                FailureDetailView(failure: entry.failure)
                            }
                        }
                    }
                    .navigationTitle("Why it failed")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingFailureDetail = false }
                        }
                    }
                }
            }
    }

    private var sections: [MathSection] {
        var sections: [MathSection] = [
            MathSection(title: "Problem", kind: .plain, body: problem.problem),
            MathSection(title: "Expected answer", kind: .expected, body: "$\(problem.answer)$"),
        ]

        guard let row else {
            sections.append(MathSection(
                title: "Status",
                kind: .note,
                badge: status.label,
                badgeColor: status == .inProgress ? .orange : .secondary,
                body: status == .inProgress
                    ? "Both models are working on this problem now. Their answers will appear here as soon as it's graded."
                    : "This problem hasn't been reached yet. It will fill in automatically as the run gets to it."))
            return sections
        }

        sections.append(MathSection(
            title: "Out of the box",
            kind: .baseline,
            badge: badgeText(row.baseline.verdict),
            badgeColor: badgeColor(row.baseline.verdict),
            body: row.baselineText,
            extractedAnswer: row.baseline.extractedAnswer,
            footnotes: [
                String(format: "%.1fs · %d characters", row.baseline.latency, row.baseline.responseLength),
            ] + Self.failureFootnotes(row.baseline.failure)))

        sections.append(MathSection(
            title: "Enhanced · \(configSummary)",
            kind: .enhanced,
            badge: badgeText(row.enhanced.verdict),
            badgeColor: badgeColor(row.enhanced.verdict),
            body: row.enhancedText,
            extractedAnswer: row.enhanced.extractedAnswer,
            footnotes: [
                String(format: "%.1fs · %d characters", row.enhanced.latency, row.enhanced.responseLength),
            ] + row.enhancedTrace + Self.failureFootnotes(row.enhanced.failure)))

        return sections
    }

    /// The one-line version of a failure, for the trace. The full record is
    /// behind the toolbar button; this is what you see without asking.
    private static func failureFootnotes(_ failure: RunFailure?) -> [String] {
        guard let failure else { return [] }
        var lines = ["failure: \(failure.category.title) — \(failure.causeSignature)"]
        if failure.attempts > 1 { lines.append("retried \(failure.attempts) times before giving up") }
        return lines
    }

    private func display(_ answer: String) -> String {
        answer.isEmpty ? "— none found —" : answer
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

/// One line in a problem worksheet: number, truncated problem text, and
/// either a status chip (live) or both verdicts (complete).
struct ProblemRowView: View {
    let index: Int
    let problem: MathProblem
    let status: ProblemStatus

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)

            VStack(alignment: .leading, spacing: 5) {
                // Raw LaTeX is unreadable at this size and a web view per row
                // is out of the question, so the summary is prettified text.
                Text(MathTextPreview.plainText(problem.problem, maxLength: 160))
                    .font(.callout)
                    .lineLimit(2)
                    .foregroundStyle(isPending ? .secondary : .primary)

                HStack(spacing: 10) {
                    Text("L\(problem.level)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    switch status {
                    case .pending:
                        Label("Pending", systemImage: "circle.dashed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    case .inProgress:
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("Running")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    case .done(let row):
                        VerdictChip(label: "base", verdict: row.baseline.verdict)
                        VerdictChip(label: "enh", verdict: row.enhanced.verdict)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var isPending: Bool { status == .pending }
}

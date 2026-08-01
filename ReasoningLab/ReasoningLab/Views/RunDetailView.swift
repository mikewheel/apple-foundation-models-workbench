import SwiftUI
import ReasoningKit

/// A finished run: headline scores, system metrics, and the per-question
/// list with drill-down. Filters make the interesting rows (where the arms
/// disagree) one tap away.
struct RunDetailView: View {
    let run: ComparisonRun
    @State private var filter: RowFilter = .all

    enum RowFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case differ = "Arms differ"
        case enhancedWins = "Enhanced wins"
        case baselineWins = "Baseline wins"
        case bothWrong = "Both wrong"

        var id: String { rawValue }

        func keeps(_ row: ComparisonRow) -> Bool {
            let base = row.baseline.verdict == .correct
            let enh = row.enhanced.verdict == .correct
            switch self {
            case .all: return true
            case .differ: return base != enh
            case .enhancedWins: return enh && !base
            case .baselineWins: return base && !enh
            case .bothWrong: return !base && !enh
            }
        }
    }

    private var filtered: [ComparisonRow] {
        run.rows.filter(filter.keeps)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    ScoreTile(
                        title: "Out of the box",
                        correct: run.baselineCorrect,
                        completed: run.rows.count,
                        tint: .gray)
                    ScoreTile(
                        title: "Enhanced",
                        correct: run.enhancedCorrect,
                        completed: run.rows.count,
                        tint: run.enhancedAccuracy >= run.baselineAccuracy ? .green : .red)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                VStack(alignment: .leading, spacing: 4) {
                    Text(run.config.summary)
                        .font(.footnote)
                    if run.interrupted {
                        Text("Stopped early — \(run.rows.count) of \(run.totalProblems) problems graded.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Cost & telemetry") {
                LabeledContent("Wall time",
                               value: Duration.seconds(run.metrics.wallTime)
                                   .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                LabeledContent("Model calls", value: "\(run.metrics.modelCalls)")
                LabeledContent("Throughput",
                               value: "\(Int(run.metrics.charactersPerSecond)) chars/s (tokens are hidden by the API)")
                if let drop = run.metrics.batteryDrop {
                    LabeledContent("Battery", value: String(format: "−%.0f%%", drop))
                }
                LabeledContent("Peak thermal state", value: run.metrics.peakThermalState)
            }
            .font(.subheadline)

            Section {
                Picker("Show", selection: $filter) {
                    ForEach(RowFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.menu)

                ForEach(filtered) { row in
                    NavigationLink {
                        QuestionDetailView(run: run, row: row)
                    } label: {
                        QuestionRow(run: run, row: row)
                    }
                }
            } header: {
                Text("\(filtered.count) problems")
            }
        }
        .navigationTitle(run.dataset == DatasetChoice.math500.rawValue ? "MATH-500 run" : "Dev 25 run")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct QuestionRow: View {
    let run: ComparisonRun
    let row: ComparisonRow

    private var problem: MathProblem? {
        Self.problemIndex[row.uniqueID]
    }

    /// Problems keyed by id, loaded once — rows only store ids.
    private static let problemIndex: [String: MathProblem] = {
        let all = (try? MathDataset.math500()) ?? []
        return Dictionary(uniqueKeysWithValues: all.map { ($0.uniqueID, $0) })
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let problem {
                Text(problem.problem)
                    .font(.callout)
                    .lineLimit(2)
                HStack(spacing: 10) {
                    Text("L\(problem.level) · \(problem.subject)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    VerdictChip(label: "base", verdict: row.baseline.verdict)
                    VerdictChip(label: "enh", verdict: row.enhanced.verdict)
                }
            } else {
                Text(row.uniqueID).font(.caption.monospaced())
            }
        }
        .padding(.vertical, 2)
    }
}

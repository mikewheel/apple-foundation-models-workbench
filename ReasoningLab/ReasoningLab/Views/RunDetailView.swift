import SwiftUI
import ReasoningKit

/// A finished run: headline scores, system metrics, and the per-question
/// list with drill-down. Filters make the interesting rows (where the arms
/// disagree) one tap away.
struct RunDetailView: View {
    let run: ComparisonRun
    @Environment(AppModel.self) private var model
    @State private var filter: RowFilter = .all

    enum RowFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case differ = "Arms differ"
        case enhancedWins = "Enhanced wins"
        case baselineWins = "Baseline wins"
        case bothWrong = "Both wrong"
        case failed = "Failed"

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
            case .failed: return row.baseline.failure != nil || row.enhanced.failure != nil
            }
        }
    }

    private var filtered: [ComparisonRow] {
        run.rows.filter(filter.keeps)
    }

    private var breakdown: FailureBreakdown { FailureBreakdown.of(run) }

    /// A run where most calls never reached the model reads as 0% — say so
    /// instead of letting it look like a real result.
    private var errorHeavy: Bool {
        guard !run.rows.isEmpty else { return false }
        let errors = run.rows.filter { $0.baseline.verdict == .error || $0.enhanced.verdict == .error }
        return Double(errors.count) / Double(run.rows.count) > 0.5
    }

    /// What actually spoiled the run, when the rows agree on a cause. The
    /// simulator used to be blamed unconditionally; now that failures carry
    /// their category, a run spoiled on a real device by throttling or by a
    /// broken safety check says so instead of being told to try a device it
    /// is already running on.
    private var errorHeavyExplanation: String {
        let generic = "Most problems failed to reach the model, so these scores mean nothing."
        guard let dominant = breakdown.byCategory(includeRecovered: false).first else {
            return generic + " In the iOS Simulator that's expected — it reports the model as available but can't run it."
        }
        switch dominant.category {
        case .backendUnavailable, .unknown:
            return generic + " In the iOS Simulator that's expected — it reports the model as available but can't run it. On a device, check that Apple Intelligence is enabled."
        default:
            return generic + " Most of them failed the same way: \(dominant.category.title.lowercased()) (\(dominant.count) rows). \(dominant.category.summary)"
        }
    }

    /// Position in the full run, so numbering survives filtering.
    private func originalIndex(of row: ComparisonRow) -> Int? {
        run.rows.firstIndex(where: { $0.uniqueID == row.uniqueID })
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

                VStack(alignment: .leading, spacing: 6) {
                    Text(run.config.summary)
                        .font(.footnote)
                    if run.interrupted {
                        Text("Stopped early — \(run.rows.count) of \(run.totalProblems) problems graded.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        if model.isResumable(run) && !model.isRunning {
                            Button {
                                model.resume(run)
                            } label: {
                                Label("Resume this run", systemImage: "play.fill")
                                    .font(.footnote.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    if errorHeavy {
                        Label(errorHeavyExplanation, systemImage: "exclamationmark.triangle.fill")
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

            Section("Failures") {
                FailureBreakdownView(
                    breakdown: breakdown,
                    droppedRecovered: run.droppedRecoveredFailures,
                    outageCooldowns: run.outageCooldowns)
            }

            Section {
                Picker("Show", selection: $filter) {
                    ForEach(RowFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.menu)

                ForEach(Array(filtered.enumerated()), id: \.element.uniqueID) { position, row in
                    if let problem = ProblemCatalog.problem(row.uniqueID) {
                        NavigationLink {
                            ProblemDetailView(
                                problem: problem,
                                row: row,
                                status: .done(row),
                                configSummary: run.config.summary)
                        } label: {
                            ProblemRowView(
                                index: originalIndex(of: row) ?? position,
                                problem: problem,
                                status: .done(row))
                        }
                    } else {
                        // The problem text is unavailable (dataset changed, or
                        // a run recorded against a different set). Show the
                        // verdicts anyway rather than a missing row.
                        HStack(spacing: 10) {
                            Text(row.uniqueID)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Spacer()
                            VerdictChip(label: "base", verdict: row.baseline.verdict)
                            VerdictChip(label: "enh", verdict: row.enhanced.verdict)
                        }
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

import Combine
import ReasoningKit
import SwiftUI

/// The live worksheet: score race and progress up top, then every problem in
/// the evaluation set with its status, filling in as the run works through
/// them. Any problem opens for inspection at any time — pending, in flight,
/// or graded. The idle timer stays off for the duration; stopping is
/// graceful, and the partial run is kept.
struct RunView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmStop = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.runNavPath) {
            Group {
                if case .running(let progress) = model.runState {
                    worksheet(progress)
                } else {
                    // Brief moment between the last row and the results push.
                    VStack(spacing: 16) {
                        ProgressView("Finishing up…")
                        Button("Close") { model.showRunSheet = false }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("Running")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.showRunSheet = false
                    } label: {
                        Label("Hide", systemImage: "chevron.down")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.isStopping {
                        Button("Force stop", role: .destructive) { model.forceStopRun() }
                    } else {
                        Button("Stop", role: .destructive) { confirmStop = true }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Toggle(isOn: Bindable(model).worksheetOnlyDifferences) {
                        Label("Only where they disagree", systemImage: "arrow.triangle.branch")
                    }
                    .toggleStyle(.button)
                    .font(.footnote)
                }
            }
            .navigationDestination(for: String.self) { problemID in
                if let problem = model.runProblems.first(where: { $0.uniqueID == problemID }) {
                    ProblemDetailView(
                        problem: problem,
                        row: model.completedRows[problemID],
                        status: model.status(for: problem),
                        configSummary: model.config.summary)
                } else {
                    // The run ended (state cleared) while this was pushed.
                    ContentUnavailableView(
                        "Problem unavailable",
                        systemImage: "questionmark.square",
                        description: Text("This run has finished — open it from Past runs to see the results."))
                }
            }
            .confirmationDialog(
                "Stop this run?",
                isPresented: $confirmStop,
                titleVisibility: .visible
            ) {
                Button("Stop and keep partial results", role: .destructive) {
                    model.stopRun()
                }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text("The problem in flight finishes first; everything graded so far is saved.")
            }
        }
    }

    @ViewBuilder
    private func worksheet(_ progress: RunProgress) -> some View {
        ScrollViewReader { proxy in
            worksheetList(progress)
                .safeAreaInset(edge: .bottom, alignment: .trailing) {
                    // Compact and trailing so it obscures as little of the
                    // worksheet as possible. Only offered when the target row
                    // is actually on the list — under the disagreements filter
                    // the running problem has no verdicts yet, so scrolling to
                    // it would silently do nothing.
                    if let current = model.inProgressID,
                       visibleProblems.contains(where: { $0.uniqueID == current }) {
                        Button {
                            withAnimation { proxy.scrollTo(current, anchor: .center) }
                        } label: {
                            Label("Now", systemImage: "location.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, 6)
                    }
                }
        }
    }

    @ViewBuilder
    private func worksheetList(_ progress: RunProgress) -> some View {
        List {
            Section {
                VStack(spacing: 18) {
                    HStack(spacing: 16) {
                        ScoreTile(
                            title: "Out of the box",
                            correct: progress.baselineCorrect,
                            completed: progress.completed,
                            tint: .gray)
                        ScoreTile(
                            title: "Enhanced",
                            correct: progress.enhancedCorrect,
                            completed: progress.completed,
                            tint: .green)
                    }

                    VStack(spacing: 8) {
                        ProgressView(value: progress.fraction)
                        HStack {
                            Text("\(progress.completed) of \(progress.total)")
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            if let eta = progress.etaSeconds {
                                Text("≈ \(Duration.seconds(eta).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))) left")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else if progress.completed == 0 {
                                Text("estimating…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if model.isStopping {
                        StoppingBanner()
                    }

                    TelemetryStrip()
                }
                .padding(.vertical, 6)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
            }

            Section {
                if visibleProblems.isEmpty {
                    ContentUnavailableView(
                        "No disagreements yet",
                        systemImage: "equal.circle",
                        description: Text("Both arms have answered every graded problem the same way so far."))
                        .listRowBackground(Color.clear)
                }
                ForEach(visibleProblems, id: \.uniqueID) { problem in
                    NavigationLink(value: problem.uniqueID) {
                        ProblemRowView(
                            index: indexOf(problem),
                            problem: problem,
                            status: model.status(for: problem))
                    }
                    .id(problem.uniqueID)
                }
            } header: {
                Text(model.worksheetOnlyDifferences ? "Disagreements" : "Problems")
            } footer: {
                Text("Tap any problem to see its full text and both models' answers. Rows fill in as the run reaches them.")
            }
        }
        .listStyle(.insetGrouped)
    }

    /// Original position, so numbering stays stable when the list is filtered.
    private func indexOf(_ problem: MathProblem) -> Int {
        model.runProblems.firstIndex(where: { $0.uniqueID == problem.uniqueID }) ?? 0
    }

    private var visibleProblems: [MathProblem] {
        guard model.worksheetOnlyDifferences else { return model.runProblems }
        return model.runProblems.filter { problem in
            // Keep the running problem visible so the filtered view still has
            // a live anchor (and the "Now" button a target).
            if problem.uniqueID == model.inProgressID { return true }
            guard case .done(let row) = model.status(for: problem) else { return false }
            return (row.baseline.verdict == .correct) != (row.enhanced.verdict == .correct)
        }
    }
}

struct ScoreTile: View {
    var title: String
    var correct: Int
    var completed: Int
    var tint: Color

    private var accuracy: Double {
        completed > 0 ? Double(correct) / Double(completed) : 0
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(accuracy, format: .percent.precision(.fractionLength(1)))
                .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text("\(correct) correct")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Shown after Stop is requested: the engine finishes the problem in flight
/// before it can wrap up, which with self-consistency means several more
/// model calls. Without this the screen just looks frozen.
struct StoppingBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Stopping…").fontWeight(.semibold)
            }
            Text("Finishing the problem in flight so its result isn't half-graded. That can take a minute when several samples are in play.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(role: .destructive) {
                model.forceStopRun()
            } label: {
                Label("Stop now and keep what's graded", systemImage: "xmark.circle.fill")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct VerdictChip: View {
    var label: String
    var verdict: Verdict

    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            switch verdict {
            case .correct:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .incorrect:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .refused:
                Image(systemName: "hand.raised.circle.fill").foregroundStyle(.orange)
            case .error:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .font(.caption)
    }
}

/// Battery + thermal readouts while the run cooks the phone.
struct TelemetryStrip: View {
    @State private var battery: Float = UIDevice.current.batteryLevel
    @State private var thermal = ProcessInfo.processInfo.thermalState

    private let timer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 16) {
            if battery >= 0 {
                Label(
                    "\(Int(battery * 100))%",
                    systemImage: battery > 0.2 ? "battery.75percent" : "battery.25percent")
            }
            Label(thermalLabel, systemImage: "thermometer.medium")
                .foregroundStyle(thermalColor)
            Spacer()
            Label("Stays running while the app is open", systemImage: "info.circle")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .onReceive(timer) { _ in
            battery = UIDevice.current.batteryLevel
            thermal = ProcessInfo.processInfo.thermalState
        }
    }

    private var thermalLabel: String {
        switch thermal {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    private var thermalColor: Color {
        switch thermal {
        case .nominal: return .secondary
        case .fair: return .yellow
        case .serious, .critical: return .red
        @unknown default: return .secondary
        }
    }
}

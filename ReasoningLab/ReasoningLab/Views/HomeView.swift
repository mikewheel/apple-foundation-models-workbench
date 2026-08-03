import SwiftUI
import ReasoningKit

/// Landing screen: what will run, how it's configured, past runs, and the
/// one button that matters. A hidden-but-running benchmark shows up as a
/// live progress card; a freshly finished run pushes straight into results.
struct HomeView: View {
    /// Shown here, in the guide, and in the config screen so the recurring
    /// "the book" references throughout the app have a clear source.
    static let attributionMarkdown = "Techniques and evaluation method implemented according to *Build a Reasoning Model (From Scratch)* by Sebastian Raschka."

    /// The attribution with its title italicised. Falls back to the raw string
    /// if the markdown ever fails to parse, rather than dropping the credit.
    static var attributionText: Text {
        if let attributed = try? AttributedString(markdown: attributionMarkdown) {
            return Text(attributed)
        }
        return Text(attributionMarkdown)
    }

    @Environment(AppModel.self) private var model
    @State private var showConfig = false
    @State private var navPath = NavigationPath()

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $navPath) {
            List {
                Section {
                    Self.attributionText
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 8, trailing: 20))
                }

                if let reason = model.availability.reason {
                    Section {
                        Label(reason, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    }
                }

                Section("Experiment") {
                    Picker("Dataset", selection: $model.dataset) {
                        ForEach(DatasetChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.isRunning)
                    Text(model.dataset.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        showConfig = true
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Enhancements")
                                Spacer()
                                Image(systemName: "slider.horizontal.3")
                                    .foregroundStyle(.tint)
                            }
                            Text(model.config.summary)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        GuideView()
                    } label: {
                        Label("What the Knobs Do", systemImage: "questionmark.circle")
                            .font(.callout)
                    }
                }

                if case .running(let progress) = model.runState {
                    Section {
                        Button {
                            model.showRunSheet = true
                        } label: {
                            RunningCard(progress: progress)
                        }
                        .buttonStyle(.plain)
                    } footer: {
                        Text("The run keeps going while ReasoningLab is open — switching apps or locking the phone pauses it. Progress is saved as it goes, so nothing is lost either way. Tap to reopen.")
                    }
                } else {
                    Section {
                        Button {
                            model.startRun()
                        } label: {
                            // Text only, full width: an SF Symbol here would
                            // center the icon+text pair, leaving the words
                            // visibly right of center.
                            Text("Start Experiment")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .disabled(!model.availability.isAvailable)
                    } footer: {
                        Text("Runs the plain out-of-the-box model and your enhanced pipeline side by side on every problem, grading both with the book's verifier.")
                    }
                }

                if let resumable = model.savedRuns.first(where: model.isResumable), !model.isRunning {
                    Section {
                        Button {
                            model.resume(resumable)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Resume last run", systemImage: "play.circle.fill")
                                    .font(.callout.weight(.medium))
                                Text("\(resumable.rows.count) of \(resumable.totalProblems) problems graded — picks up where it stopped, with that run's settings.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !model.savedRuns.isEmpty {
                    Section("Past runs") {
                        ForEach(model.savedRuns) { run in
                            NavigationLink(value: run.id) {
                                PastRunRow(run: run)
                            }
                            .swipeActions(edge: .leading) {
                                if model.isResumable(run) {
                                    Button {
                                        model.resume(run)
                                    } label: {
                                        Label("Resume", systemImage: "play.fill")
                                    }
                                    .tint(.green)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for offset in offsets {
                                model.delete(model.savedRuns[offset])
                            }
                        }
                    }
                }
            }
            .navigationTitle("Reasoning Lab")
            .sheet(isPresented: $showConfig) {
                ConfigView()
            }
            .fullScreenCover(isPresented: $model.showRunSheet) {
                RunView()
            }
            .navigationDestination(for: UUID.self) { id in
                if let run = model.savedRuns.first(where: { $0.id == id }) {
                    RunDetailView(run: run)
                } else {
                    ContentUnavailableView(
                        "Run not found", systemImage: "questionmark.folder")
                }
            }
            .onChange(of: model.lastFinishedRunID) { _, id in
                // A run just finished (possibly while this screen was hidden):
                // land directly on its results.
                guard let id else { return }
                model.lastFinishedRunID = nil
                navPath.append(id)
            }
            .alert(
                "Run failed",
                isPresented: failedBinding,
                actions: { Button("OK") { model.dismissRunResult() } },
                message: { Text(failureMessage) })
        }
    }

    private var failedBinding: Binding<Bool> {
        Binding(
            get: {
                if case .failed = model.runState { return true }
                return false
            },
            set: { if !$0 { model.dismissRunResult() } })
    }

    private var failureMessage: String {
        if case .failed(let message) = model.runState { return message }
        return ""
    }
}

/// Compact live-progress card for a run that's cooking while hidden.
struct RunningCard: View {
    let progress: RunProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Run in progress", systemImage: "hourglass")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(progress.completed)/\(progress.total)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: progress.fraction)
            HStack(spacing: 12) {
                ScorePill(
                    label: "base",
                    value: progress.completed > 0
                        ? Double(progress.baselineCorrect) / Double(progress.completed) : 0,
                    tint: .secondary)
                ScorePill(
                    label: "enhanced",
                    value: progress.completed > 0
                        ? Double(progress.enhancedCorrect) / Double(progress.completed) : 0,
                    tint: .green)
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct PastRunRow: View {
    let run: ComparisonRun

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(run.dataset == DatasetChoice.math500.rawValue ? "MATH-500" : "Dev 25")
                    .fontWeight(.medium)
                if run.interrupted {
                    Text("partial \(run.rows.count)/\(run.totalProblems)")
                        .font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
                Text(run.startedAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                ScorePill(label: "base", value: run.baselineAccuracy, tint: .secondary)
                ScorePill(label: "enhanced", value: run.enhancedAccuracy, tint: .green)
                Spacer()
                Text(run.config.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ScorePill: View {
    var label: String
    var value: Double
    var tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value, format: .percent.precision(.fractionLength(1)))
                .fontWeight(.semibold)
                .foregroundStyle(tint == .secondary ? Color.primary : tint)
        }
        .font(.caption)
    }
}

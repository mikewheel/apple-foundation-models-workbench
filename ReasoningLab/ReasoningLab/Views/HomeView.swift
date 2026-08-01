import SwiftUI
import ReasoningKit

/// Landing screen: what will run, how it's configured, past runs, and the
/// one button that matters.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showConfig = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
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
                        Label("What do these techniques do?", systemImage: "questionmark.circle")
                            .font(.callout)
                    }
                }

                Section {
                    Button {
                        model.startRun()
                    } label: {
                        Label(
                            model.isRunning ? "Run in progress…" : "Start comparison run",
                            systemImage: model.isRunning ? "hourglass" : "play.fill")
                            .frame(maxWidth: .infinity)
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowInsets(EdgeInsets())
                    .padding(.vertical, 4)
                    .disabled(model.isRunning || !model.availability.isAvailable)
                } footer: {
                    Text("Runs the plain out-of-the-box model and your enhanced pipeline side by side on every problem, grading both with the book's verifier.")
                }

                if !model.savedRuns.isEmpty {
                    Section("Past runs") {
                        ForEach(model.savedRuns) { run in
                            NavigationLink(value: run.id) {
                                PastRunRow(run: run)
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
            .navigationTitle("ReasoningLab")
            .sheet(isPresented: $showConfig) {
                ConfigView()
            }
            .fullScreenCover(isPresented: .constant(model.isRunning)) {
                RunView()
            }
            .sheet(item: finishedRunBinding) { run in
                NavigationStack {
                    RunDetailView(run: run)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { model.dismissRunResult() }
                            }
                        }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let run = model.savedRuns.first(where: { $0.id == id }) {
                    RunDetailView(run: run)
                }
            }
            .alert(
                "Run failed",
                isPresented: failedBinding,
                actions: { Button("OK") { model.dismissRunResult() } },
                message: { Text(failureMessage) })
        }
    }

    /// Presents the freshly finished run as a sheet, once.
    private var finishedRunBinding: Binding<ComparisonRun?> {
        Binding(
            get: {
                if case .finished(let run) = model.runState { return run }
                return nil
            },
            set: { if $0 == nil { model.dismissRunResult() } })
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

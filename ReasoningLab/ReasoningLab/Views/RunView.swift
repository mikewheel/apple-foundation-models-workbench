import SwiftUI
import ReasoningKit

/// Full-screen live progress: score race, progress toward the full set, ETA,
/// and system telemetry. The idle timer is off for the duration (plan §6.3);
/// stopping is graceful — the partial run is saved like any other.
struct RunView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            Group {
                if case .running(let progress) = model.runState {
                    content(progress)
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
    private func content(_ progress: RunProgress) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                // The race.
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
                        .progressViewStyle(.linear)
                    HStack {
                        Text("\(progress.completed) of \(progress.total)")
                            .font(.subheadline.monospacedDigit())
                        Spacer()
                        if let eta = progress.etaSeconds {
                            Text("≈ \(Duration.seconds(eta).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) left")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if model.isStopping {
                    StoppingBanner()
                }

                if let row = progress.latestRow {
                    LatestRowCard(row: row)
                }

                TelemetryStrip()

                Text(model.config.summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Label("Hide this screen anytime — the run keeps going.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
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

/// The most recently graded problem, as a ticker.
struct LatestRowCard: View {
    let row: ComparisonRow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.uniqueID)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                VerdictChip(label: "base", verdict: row.baseline.verdict)
                VerdictChip(label: "enhanced", verdict: row.enhanced.verdict)
                Spacer()
                Text("\(row.enhanced.latency + row.baseline.latency, format: .number.precision(.fractionLength(1)))s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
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
        HStack(spacing: 20) {
            if battery >= 0 {
                Label(
                    "\(Int(battery * 100))%",
                    systemImage: battery > 0.2 ? "battery.75percent" : "battery.25percent")
            }
            Label(thermalLabel, systemImage: "thermometer.medium")
                .foregroundStyle(thermalColor)
            Spacer()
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

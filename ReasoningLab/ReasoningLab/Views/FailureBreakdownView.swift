import SwiftUI
import ReasoningKit

/// What went wrong across a run, and how often.
///
/// A run's scores say how many problems were lost; they never say to what. On
/// a long unattended batch that distinction is the whole story — a run spoiled
/// by the system throttling us and a run spoiled by wrong answers look
/// identical in the headline and mean opposite things.
struct FailureBreakdownView: View {
    let breakdown: FailureBreakdown
    let droppedRecovered: Int
    /// How many times the run paused to wait out a burst of failures.
    let outageCooldowns: Int

    var body: some View {
        if breakdown.isEmpty && outageCooldowns == 0 {
            Label("No failures — every call reached the model.", systemImage: "checkmark.seal")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            headline
            ForEach(breakdown.byCategory(), id: \.category) { entry in
                CategoryRow(
                    category: entry.category,
                    count: entry.count,
                    recovered: recoveredCount(for: entry.category))
            }
            signatures
            explanation
        }
    }

    // MARK: - Pieces

    private var headline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(headlineText)
                .font(.subheadline.weight(.medium))
            if breakdown.attemptCount > 0 {
                Text(String(
                    format: "%.1f%% of %d model calls hit a failure.",
                    breakdown.attemptFailureRate * 100, breakdown.attemptCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if droppedRecovered > 0 {
                Text("\(droppedRecovered) further recovered failures were not kept (retention limit).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if outageCooldowns > 0 {
                // Time the run spent deliberately doing nothing. Worth saying
                // out loud: it inflates wall time, and a run that paused a lot
                // met a struggling device even if it scored cleanly.
                Text("Paused \(outageCooldowns) time\(outageCooldowns == 1 ? "" : "s") to wait out a burst of failures.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var headlineText: String {
        let lost = breakdown.terminal.count
        let saved = breakdown.recovered.count
        switch (lost, saved) {
        case (0, let s):
            return "\(s) failure\(s == 1 ? "" : "s") recovered by retry; no rows lost."
        case (let l, 0):
            return "\(l) failed row\(l == 1 ? "" : "s")."
        case (let l, let s):
            return "\(l) failed row\(l == 1 ? "" : "s"), plus \(s) recovered by retry."
        }
    }

    /// The tally the question "which errors are coming up most often" actually
    /// wants: the underlying domain and code, not our own category name.
    @ViewBuilder
    private var signatures: some View {
        let entries = breakdown.bySignature().prefix(6)
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("Most common")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ForEach(Array(entries), id: \.signature) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.signature)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text("\(entry.count)")
                            .font(.caption.monospacedDigit().weight(.medium))
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    /// The guardrail case is the one that reads wrong without a sentence of
    /// explanation: a maths benchmark tripping a "sensitive content" error
    /// looks like a judgement about the questions, and is not one.
    @ViewBuilder
    private var explanation: some View {
        if breakdown.all.contains(where: { $0.category == .guardrailUnavailable }) {
            Label(
                "The on-device safety classifier failed to run on these calls. That's the check breaking, not the content being judged — nothing in the dataset was found unsafe. These are retried automatically.",
                systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
    }

    private func recoveredCount(for category: FailureCategory) -> Int {
        breakdown.recovered.count { $0.category == category }
    }
}

/// One category line: name, what it means, and how many were retried away.
private struct CategoryRow: View {
    let category: FailureCategory
    let count: Int
    let recovered: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(category.tint)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(.subheadline)
                Text(category.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(count)")
                    .font(.subheadline.monospacedDigit().weight(.medium))
                if recovered > 0 {
                    Text("\(recovered) retried")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }
        }
    }
}

/// Everything about one failure, for the problem drill-down.
struct FailureDetailView: View {
    let failure: RunFailure

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(failure.category.tint).frame(width: 7, height: 7)
                Text(failure.category.title)
                    .font(.subheadline.weight(.medium))
                if failure.recovered {
                    Text("recovered")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.green)
                }
            }
            Text(failure.category.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            field("Error", failure.causeSignature, monospaced: true)
            if failure.causeSignature != failure.signature {
                field("Reported as", failure.signature, monospaced: true)
            }
            if !failure.message.isEmpty {
                field("Message", failure.message)
            }
            if failure.attempts > 1 {
                field("Attempts", "\(failure.attempts)")
            }
            field("Thermal state", failure.thermalState)
            field("At", failure.occurredAt.formatted(date: .omitted, time: .standard))

            if !failure.metadata.isEmpty {
                Text("Framework metadata")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                ForEach(failure.metadata.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                    field(k, v, monospaced: true)
                }
            }

            if !failure.underlying.isEmpty {
                Text("Underlying errors")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                ForEach(Array(failure.underlying.enumerated()), id: \.offset) { _, under in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(under.signature)
                            .font(.caption.monospaced())
                        if !under.message.isEmpty {
                            Text(under.message)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func field(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(monospaced ? .caption.monospaced() : .caption)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

extension FailureCategory {
    /// Short label for a list row. The raw values are camelCase identifiers;
    /// these are what a person reads.
    var title: String {
        switch self {
        case .refused: return "Refused"
        case .rateLimited: return "Rate limited"
        case .contextOverflow: return "Context overflow"
        case .timeout: return "Timed out"
        case .guardrailUnavailable: return "Safety check unavailable"
        case .unsupported: return "Unsupported request"
        case .backendUnavailable: return "Backend unavailable"
        case .grading: return "Grading failed"
        case .cancelled: return "Cancelled"
        case .unknown: return "Unclassified"
        }
    }

    /// Orange for anything the system did to us, red for our own bugs, grey
    /// for a stop the user asked for.
    var tint: Color {
        switch self {
        case .refused: return .purple
        case .rateLimited, .timeout, .guardrailUnavailable, .backendUnavailable: return .orange
        case .contextOverflow, .unsupported, .grading: return .red
        case .cancelled: return .secondary
        case .unknown: return .yellow
        }
    }
}

import Foundation
import Observation
import FoundationModels

/// Drives one chat: takes the composer text, persists the user message, runs the
/// on-device model (streaming), and threads tool calls + reasoning into the
/// persisted message list. Bridges FoundationModels streaming to SwiftData with
/// coalesced saves.
@MainActor
@Observable
final class ChatViewModel {
    let session: ChatSession

    var draft: String = ""
    private(set) var isSending: Bool = false
    var errorText: String?
    private(set) var toolWarnings: [String] = []
    private(set) var availability: ModelAvailability = .available

    @ObservationIgnored private let store: ChatStore
    @ObservationIgnored private let engine: ChatEngine
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Persist at most this often while tokens stream in (SwiftUI still redraws
    /// live from the in-memory `@Model` mutation between saves).
    private let saveInterval: TimeInterval = 0.25

    init(session: ChatSession, store: ChatStore, engine: ChatEngine) {
        self.session = session
        self.store = store
        self.engine = engine
    }

    var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSending
            && availability.isAvailable
    }

    func refreshAvailability() {
        availability = .current()
    }

    /// Force the engine to rebuild (new tools/instructions) on the next send.
    func configChanged() {
        engine.invalidate()
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, task == nil else { return }
        guard availability.isAvailable else {
            errorText = availability.reason
            return
        }
        draft = ""
        errorText = nil
        isSending = true
        task = Task { [weak self] in
            await self?.stream(userText: text)
            self?.isSending = false
            self?.task = nil
        }
    }

    /// Cancel an in-flight response, keeping whatever streamed so far.
    func stop() {
        task?.cancel()
    }

    // MARK: - Streaming

    private func stream(userText: String) async {
        // Conversation context is everything BEFORE this new turn.
        let history = session.orderedMessages
            .filter { $0.role != .tool }
            .map { TranscriptTurn(role: $0.role, text: $0.text) }

        store.appendMessage(to: session, role: .user, text: userText)
        store.autoTitleIfNeeded(session, from: userText)

        let serverRefs = store.enabledServerRefs(for: session)
        await engine.ensureSession(instructions: session.systemInstructions,
                                   serverRefs: serverRefs,
                                   history: history)
        toolWarnings = engine.toolWarnings

        var assistant: ChatMessage?
        var toolMessages: [ChatMessage] = []
        var seenCallIDs = Set<String>()
        var seenOutputIDs = Set<String>()
        var didReason = false
        var reasoningSegments = 0
        var lastSave = Date.distantPast

        func finalize() {
            if let assistant {
                assistant.isStreaming = false
                assistant.didReason = didReason
                assistant.reasoningSegments = reasoningSegments
            }
            store.touch(session)
            store.save()
        }

        do {
            let stream = try engine.streamResponse(to: userText, reasoning: session.reasoningEffort)

            for try await snapshot in stream {
                if Task.isCancelled { break }

                for entry in snapshot.transcriptEntries {
                    switch entry {
                    case .toolCalls(let calls):
                        for call in calls where seenCallIDs.insert(call.id).inserted {
                            let msg = store.appendMessage(
                                to: session, role: .tool, text: "",
                                toolName: call.toolName,
                                toolDetailJSON: call.arguments.jsonString)
                            toolMessages.append(msg)
                        }
                    case .toolOutput(let output):
                        guard seenOutputIDs.insert(output.id).inserted else { continue }
                        if let target = toolMessages.first(where: {
                            $0.toolName == output.toolName && $0.text.isEmpty
                        }) {
                            target.text = Self.segmentsText(output.segments)
                            store.save()
                        }
                    case .reasoning(let reasoning):
                        didReason = true
                        reasoningSegments += reasoning.segments.count
                    default:
                        break
                    }
                }

                let content = snapshot.content
                if !content.isEmpty {
                    if let assistant {
                        assistant.text = content
                    } else {
                        assistant = store.appendMessage(to: session, role: .assistant,
                                                        text: content, isStreaming: true)
                    }
                    if Date().timeIntervalSince(lastSave) > saveInterval {
                        store.save()
                        lastSave = Date()
                    }
                }
            }
            finalize()
        } catch is CancellationError {
            finalize()
        } catch {
            errorText = friendlyMessage(for: error)
            finalize()
        }
    }

    private static func segmentsText(_ segments: [Transcript.Segment]) -> String {
        segments.compactMap { segment -> String? in
            if case .text(let text) = segment { return text.content }
            return nil
        }.joined()
    }

    private func friendlyMessage(for error: Error) -> String {
        // Full detail (including FoundationModels error case + debug description)
        // goes to the Xcode console so failures are diagnosable.
        print("[PocketLLM] generation failed: \(String(reflecting: error))")
        let base = error.localizedDescription
        return base.isEmpty ? "The model couldn't complete that request." : base
    }
}

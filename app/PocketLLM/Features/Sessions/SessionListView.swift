import SwiftUI
import SwiftData

/// The sidebar: every chat, newest first. New / rename / delete live here.
struct SessionListView: View {
    @Environment(ChatStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Query(sort: \ChatSession.updatedAt, order: .reverse) private var sessions: [ChatSession]
    @Binding var selection: ChatSession?

    @State private var showSettings = false
    @State private var renameTarget: ChatSession?
    @State private var renameText = ""

    var body: some View {
        List(selection: $selection) {
            ForEach(sessions) { session in
                row(session)
                    .tag(session)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { delete(session) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button { beginRename(session) } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        .tint(.indigo)
                    }
                    .contextMenu {
                        Button { beginRename(session) } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { delete(session) } label: { Label("Delete", systemImage: "trash") }
                    }
            }
        }
        .navigationTitle("PocketLLM")
        .overlay {
            if sessions.isEmpty {
                ContentUnavailableView {
                    Label("No chats yet", systemImage: "bubble.left")
                } description: {
                    Text("Tap + to start chatting with the on-device model.")
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: newChat) { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New chat")
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
        }
        .alert("Rename chat", isPresented: renameBinding) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Save") {
                if let target = renameTarget { store.rename(target, to: renameText) }
                renameTarget = nil
            }
        }
    }

    private func row(_ session: ChatSession) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(session.title).lineLimit(1)
            Text(session.updatedAt, format: .relative(presentation: .named))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } })
    }

    private func newChat() {
        let session = store.createSession(defaultInstructions: settings.defaultSystemInstructions,
                                          defaultReasoning: settings.defaultReasoning)
        selection = session
    }

    private func beginRename(_ session: ChatSession) {
        renameText = session.title
        renameTarget = session
    }

    private func delete(_ session: ChatSession) {
        if selection == session { selection = nil }
        store.delete(session)
    }
}

import SwiftUI
import SwiftData

/// Per-chat settings: reasoning effort, system instructions, and which app-level
/// MCP servers this chat may use. Presented as a sheet from the chat toolbar.
struct SessionConfigView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: ChatSession
    /// Called when something the engine bakes in (instructions / tools) changed,
    /// so the session is rebuilt before the next turn.
    let onChange: () -> Void

    @Query(sort: \MCPServerConfig.createdAt) private var servers: [MCPServerConfig]

    var body: some View {
        Form {
            Section("Reasoning effort") {
                Picker("Reasoning", selection: reasoningBinding) {
                    ForEach(ReasoningEffort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if ModelCapabilities.current().reasoning {
                    Text(session.reasoningEffort.detail)
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("This device's on-device model doesn't support reasoning levels, so this setting has no effect here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                TextField("You are a helpful assistant…",
                          text: $session.systemInstructions, axis: .vertical)
                    .lineLimit(3...8)
            } header: {
                Text("System instructions")
            } footer: {
                Text("Sets the model's persona and rules for this chat.")
            }

            Section {
                let enabled = servers.filter { $0.enabledAppLevel }
                if enabled.isEmpty {
                    Text("No MCP servers are enabled app-wide. Add one in Settings.")
                        .foregroundStyle(.secondary).font(.callout)
                } else {
                    ForEach(enabled) { server in
                        Toggle(isOn: serverBinding(server)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.displayName)
                                Text(server.urlString)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            } header: {
                Text("MCP tools for this chat")
            } footer: {
                Text("Enabled servers expose their tools to the model in this chat. Tool calls use the network; the model's own replies stay on-device.")
            }
        }
        .navigationTitle("Chat settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onDisappear(perform: commit)
    }

    private var reasoningBinding: Binding<ReasoningEffort> {
        Binding(get: { session.reasoningEffort },
                set: { session.reasoningEffort = $0; store.save() })
    }

    private func serverBinding(_ server: MCPServerConfig) -> Binding<Bool> {
        Binding(get: { session.isServerEnabled(server.id) },
                set: { session.setServer(server.id, enabled: $0); commit() })
    }

    /// Persist edits and tell the engine to rebuild before the next turn.
    private func commit() {
        session.updatedAt = Date()
        store.save()
        onChange()
    }
}

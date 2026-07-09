import SwiftUI
import SwiftData

/// App-wide settings: model status, new-chat defaults, and the registry of MCP
/// servers.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \MCPServerConfig.createdAt) private var servers: [MCPServerConfig]
    @State private var addingServer = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("On-device model") {
                availabilityRow
            }

            Section {
                Picker("Default reasoning", selection: Binding(
                    get: { settings.defaultReasoning },
                    set: { settings.defaultReasoning = $0 })) {
                    ForEach(ReasoningEffort.allCases) { Text($0.label).tag($0) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Default system instructions")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("Optional", text: $settings.defaultSystemInstructions, axis: .vertical)
                        .lineLimit(2...6)
                }
            } header: {
                Text("New chat defaults")
            } footer: {
                Text("Used when you start a new chat. Existing chats keep their own settings.")
            }

            Section {
                if servers.isEmpty {
                    Text("No servers yet.").foregroundStyle(.secondary)
                }
                ForEach(servers) { server in
                    NavigationLink { MCPServerEditView(server: server) } label: {
                        serverRow(server)
                    }
                }
                .onDelete(perform: deleteServers)

                Button { addingServer = true } label: {
                    Label("Add MCP server", systemImage: "plus")
                }
            } header: {
                Text("MCP servers")
            } footer: {
                Text("Registered app-wide. Choose which ones a chat uses from that chat's settings. The on-device model works offline; MCP tools require the network.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sheet(isPresented: $addingServer) {
            NavigationStack { MCPServerEditView(server: nil) }
        }
    }

    @ViewBuilder
    private var availabilityRow: some View {
        let availability = ModelAvailability.current()
        if availability.isAvailable {
            Label("Available", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
            let caps = ModelCapabilities.current()
            let supported = caps.supportedNames
            HStack {
                Text("Supports").foregroundStyle(.secondary)
                Spacer()
                Text(supported.isEmpty ? "basic chat only" : supported.joined(separator: ", "))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            .font(.caption)
            if !caps.reasoning {
                Text("This model doesn't support reasoning levels — the reasoning-effort picker has no effect on it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Label {
                Text(availability.reason ?? "Unavailable")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.callout)
        }
    }

    private func serverRow(_ server: MCPServerConfig) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.displayName)
                Text(server.urlString)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if !server.enabledAppLevel {
                Text("Off").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func deleteServers(_ offsets: IndexSet) {
        for index in offsets {
            let server = servers[index]
            let id = server.id
            KeychainStore.deleteToken(for: id)
            store.context.delete(server)
            Task { await MCPClient.shared.invalidate(id) }
        }
        store.save()
    }
}

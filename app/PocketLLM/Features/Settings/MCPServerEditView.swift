import SwiftUI
import SwiftData

/// Add or edit one MCP server: name, URL, optional bearer token, and an on/off
/// switch. "Test connection" actually hits the server and lists its tools.
struct MCPServerEditView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// nil = adding a new server.
    let server: MCPServerConfig?

    @State private var name = ""
    @State private var urlString = ""
    @State private var token = ""
    @State private var enabled = true
    @State private var test: TestState = .idle

    private enum TestState: Equatable {
        case idle, testing
        case success(String)
        case failure(String)
    }

    var body: some View {
        Form {
            Section("Server") {
                TextField("Name (optional)", text: $name)
                TextField("https://example.com/mcp", text: $urlString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }

            Section {
                SecureField("Bearer token (optional)", text: $token)
            } header: {
                Text("Authentication")
            } footer: {
                Text("Sent as “Authorization: Bearer …”. Stored in the device Keychain, never in the chat database.")
            }

            Section {
                Toggle("Enabled app-wide", isOn: $enabled)
            } footer: {
                Text("When off, no chat can use this server.")
            }

            Section {
                Button(action: { Task { await runTest() } }) {
                    HStack {
                        if test == .testing { ProgressView() }
                        Text("Test connection")
                    }
                }
                .disabled(validURL == nil || test == .testing)

                switch test {
                case .success(let message):
                    Label(message, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).font(.callout)
                case .failure(let message):
                    Label(message, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red).font(.callout)
                default:
                    EmptyView()
                }
            }
        }
        .navigationTitle(server == nil ? "Add server" : "Edit server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(validURL == nil)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .onAppear(perform: load)
    }

    private var validURL: URL? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { return nil }
        return url
    }

    private func load() {
        guard let server else { return }
        name = server.name
        urlString = server.urlString
        enabled = server.enabledAppLevel
        token = server.hasAuth ? (KeychainStore.token(for: server.id) ?? "") : ""
    }

    private func runTest() async {
        guard let url = validURL else { return }
        test = .testing
        let ref = MCPServerRef(id: server?.id ?? UUID(),
                               name: name.isEmpty ? (url.host ?? "server") : name,
                               url: url,
                               token: token.isEmpty ? nil : token)
        do {
            let tools = try await MCPClient.shared.testConnection(ref: ref)
            let list = tools.prefix(6).joined(separator: ", ")
            let suffix = tools.count > 6 ? ", …" : ""
            test = .success(tools.isEmpty
                ? "Connected. No tools advertised."
                : "Connected. \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(list)\(suffix)")
        } catch {
            test = .failure(error.localizedDescription)
        }
    }

    private func save() {
        guard let url = validURL else { return }
        let target: MCPServerConfig
        if let server {
            target = server
            target.name = name
            target.urlString = url.absoluteString
            target.enabledAppLevel = enabled
        } else {
            target = MCPServerConfig(name: name, urlString: url.absoluteString, enabledAppLevel: enabled)
            store.context.insert(target)
        }

        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        KeychainStore.setToken(trimmedToken.isEmpty ? nil : trimmedToken, for: target.id)
        target.hasAuth = !trimmedToken.isEmpty

        store.save()
        let id = target.id
        Task { await MCPClient.shared.invalidate(id) }
        dismiss()
    }
}

import SwiftUI

/// Renders one message. User messages sit right, assistant left, and tool calls
/// appear as a distinct collapsible card so you can see exactly what the model
/// invoked on an MCP server.
struct MessageBubble: View {
    let message: ChatMessage
    @State private var expanded = false

    var body: some View {
        switch message.role {
        case .user:      userBubble
        case .assistant: assistantBubble
        case .tool:      toolBubble
        }
    }

    // MARK: - User

    private var userBubble: some View {
        HStack {
            Spacer(minLength: 40)
            MarkdownText(message.text)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(.white)
                .textSelection(.enabled)
        }
    }

    // MARK: - Assistant

    private var assistantBubble: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                if message.text.isEmpty && message.isStreaming {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Thinking…").foregroundStyle(.secondary)
                    }
                } else {
                    MarkdownText(message.text)
                        .textSelection(.enabled)
                }
                if message.didReason {
                    Label("Reasoned · \(message.reasoningSegments) segment\(message.reasoningSegments == 1 ? "" : "s")",
                          systemImage: "brain")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 18))
            Spacer(minLength: 40)
        }
    }

    // MARK: - Tool

    private var toolBubble: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                        Text("Called \(message.toolName ?? "tool")").fontWeight(.medium)
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                if expanded {
                    if let args = message.toolDetailJSON, !args.isEmpty {
                        detailSection("Arguments", text: prettyJSON(args))
                    }
                    if !message.text.isEmpty {
                        detailSection("Result", text: message.text)
                    } else {
                        Text("Running…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.yellow.opacity(0.35)))
            Spacer(minLength: 24)
        }
    }

    private func detailSection(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func prettyJSON(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object,
                                                       options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: pretty, encoding: .utf8)
        else { return raw }
        return string
    }
}

/// Renders text as Markdown when it parses, falling back to plain text (so a
/// half-streamed token stream never throws).
private struct MarkdownText: View {
    let raw: String
    init(_ raw: String) { self.raw = raw }

    var body: some View {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            Text(attributed)
        } else {
            Text(raw)
        }
    }
}

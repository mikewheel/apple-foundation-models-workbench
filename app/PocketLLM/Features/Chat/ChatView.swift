import SwiftUI
import SwiftData

/// One conversation: the scrolling message list, status banners, and the
/// composer. Owns a `ChatViewModel` for the session's lifetime.
struct ChatView: View {
    @Environment(ChatStore.self) private var store
    let session: ChatSession

    @State private var vm: ChatViewModel?
    @State private var showConfig = false

    var body: some View {
        Group {
            if let vm {
                ChatContentView(vm: vm, sessionID: session.id)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showConfig = true } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Chat settings")
            }
        }
        .sheet(isPresented: $showConfig) {
            NavigationStack {
                SessionConfigView(session: session) { vm?.configChanged() }
            }
        }
        .task {
            if vm == nil {
                vm = ChatViewModel(session: session, store: store, engine: ChatEngine())
            }
            vm?.refreshAvailability()
        }
    }
}

private struct ChatContentView: View {
    @Bindable var vm: ChatViewModel
    let sessionID: UUID

    var body: some View {
        VStack(spacing: 0) {
            MessageListView(sessionID: sessionID)

            if let reason = vm.availability.reason {
                banner(reason, icon: "exclamationmark.triangle.fill", tint: .orange)
            }
            ForEach(vm.toolWarnings, id: \.self) { warning in
                banner(warning, icon: "wrench.and.screwdriver.fill", tint: .yellow)
            }
            if let error = vm.errorText {
                banner(error, icon: "xmark.octagon.fill", tint: .red)
            }

            Divider()
            Composer(vm: vm)
        }
    }

    private func banner(_ text: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(tint.opacity(0.12))
    }
}

/// The scrolling message list, reactively driven by a per-session `@Query` and
/// auto-scrolling to the newest content.
private struct MessageListView: View {
    @Query private var messages: [ChatMessage]

    init(sessionID: UUID) {
        _messages = Query(
            filter: #Predicate<ChatMessage> { $0.session?.id == sessionID },
            sort: [SortDescriptor(\.orderIndex)])
    }

    private let bottomID = "bottom-anchor"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(messages) { MessageBubble(message: $0) }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .padding()
            }
            .onChange(of: messages.count) { scrollToBottom(proxy) }
            .onChange(of: messages.last?.text) { scrollToBottom(proxy) }
            .onAppear { scrollToBottom(proxy, animated: false) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard !messages.isEmpty else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(bottomID, anchor: .bottom) }
        } else {
            proxy.scrollTo(bottomID, anchor: .bottom)
        }
    }
}

private struct Composer: View {
    @Bindable var vm: ChatViewModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: $vm.draft, axis: .vertical)
                .lineLimit(1...6)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 18))
                .focused($focused)
                .disabled(!vm.availability.isAvailable)

            if vm.isSending {
                Button { vm.stop() } label: {
                    Image(systemName: "stop.circle.fill").font(.title)
                }
                .accessibilityLabel("Stop")
            } else {
                Button {
                    focused = false
                    vm.send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                }
                .disabled(!vm.canSend)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
    }
}

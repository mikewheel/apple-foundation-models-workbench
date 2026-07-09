import SwiftUI
import SwiftData

/// Sidebar of chats on the left, the selected chat on the right (a stack on
/// iPhone). The single navigation home for the app.
struct RootView: View {
    @State private var selection: ChatSession?

    var body: some View {
        NavigationSplitView {
            SessionListView(selection: $selection)
        } detail: {
            if let session = selection {
                ChatView(session: session)
                    .id(session.id)
            } else {
                ContentUnavailableView {
                    Label("No chat selected", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Pick a conversation, or start a new one with the + button.")
                }
            }
        }
    }
}

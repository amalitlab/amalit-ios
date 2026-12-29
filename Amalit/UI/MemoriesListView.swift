import SwiftUI
import AmalitKit

/// Every memory the user can read, loaded page by page.
struct MemoriesListView: View {
    @ObservedObject var memories: PagedList<Memory>

    var body: some View {
        if memories.isEmpty {
            // A fresh account lands here (sign-in auto-creates one) — make
            // the empty state a starting point, not a dead end.
            ContentUnavailableView {
                Label("No Memories Yet", systemImage: "brain")
            } description: {
                Text("Create your first memory on the Amalit portal — it will appear here, ready to search.")
            } actions: {
                Link(destination: AppState.config.portalAppURL) {
                    Text("Open the Portal")
                }
                .buttonStyle(.borderedProminent)
            }
        } else if memories.items.isEmpty && memories.error == nil {
            ProgressView("Loading…")
        } else {
            List {
                Section(memories.total.map { "Memories (\($0))" } ?? "Memories") {
                    ForEach(memories.items) { memory in
                        NavigationLink(value: memory) {
                            MemoryRow(memory: memory)
                        }
                    }
                    LoadMoreRow(list: memories)
                }
            }
        }
    }
}

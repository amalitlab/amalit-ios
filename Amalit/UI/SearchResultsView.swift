import SwiftUI
import AmalitKit

/// Search results: memories whose name matches, best match first, then the
/// nodes whose text matches. Each half loads, pages and fails on its own.
struct SearchResultsView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var memories: PagedList<Memory>
    @ObservedObject var nodes: PagedList<AmalitNode>

    var body: some View {
        if state.isSearching {
            ProgressView("Searching…")
        } else if memories.isEmpty && nodes.isEmpty {
            ContentUnavailableView.search(text: state.searchQuery)
        } else {
            List {
                if !memories.isEmpty {
                    Section(memories.total.map { "Memories (\($0))" } ?? "Memories") {
                        ForEach(memories.items) { memory in
                            NavigationLink(value: memory) {
                                MemoryRow(memory: memory)
                            }
                        }
                        moreMemories
                    }
                }
                if !nodes.isEmpty {
                    Section("Nodes") {
                        ForEach(nodes.items) { node in
                            NavigationLink(value: node) {
                                NodeRow(node: node)
                            }
                        }
                        LoadMoreRow(list: nodes)
                    }
                }
            }
        }
    }

    /// A button, not automatic loading: the nodes below stay in reach however
    /// many memories match.
    @ViewBuilder
    private var moreMemories: some View {
        if let error = memories.error {
            RetryRow(error: error, list: memories)
        } else if memories.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else if memories.hasMore {
            Button("Show More Memories") {
                Task { await memories.loadMore() }
            }
        }
    }
}

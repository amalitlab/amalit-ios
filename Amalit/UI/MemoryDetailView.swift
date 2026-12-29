import SwiftUI
import AmalitKit

/// One memory: its metadata plus a browse list of its nodes.
struct MemoryDetailView: View {
    @EnvironmentObject private var state: AppState
    let memory: Memory

    @StateObject private var nodes = PagedList<AmalitNode>()

    var body: some View {
        List {
            Section {
                if let description = memory.shortDescription, !description.isEmpty {
                    Text(description)
                }
                if let memoryClass = memory.memoryClass {
                    LabeledContent("Class", value: memoryClass)
                }
                LabeledContent("URN") {
                    Text(memory.urn)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }

            nodesSection
        }
        .navigationTitle(memory.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = AppState.config.portalURL(forURN: memory.urn) {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: url) {
                        Label("Open in Portal", systemImage: "safari")
                    }
                }
            }
        }
        .task { await loadNodes() }
    }

    @ViewBuilder
    private var nodesSection: some View {
        if nodes.isEmpty {
            Section("Nodes") {
                Text("No nodes yet.")
                    .foregroundStyle(.secondary)
            }
        } else {
            // The server has no count for a memory's nodes, so the number
            // appears once the whole list is loaded.
            Section(nodes.total.map { "Nodes (\($0))" } ?? "Nodes") {
                ForEach(nodes.items) { node in
                    NavigationLink(value: node) {
                        NodeRow(node: node)
                    }
                }
                LoadMoreRow(list: nodes)
            }
        }
    }

    private func loadNodes() async {
        guard !nodes.isStarted, let client = state.client else { return }
        nodes.onError = { [weak state] in state?.signOutIfUnauthorized($0) }
        nodes.start(client.nodes(inMemory: memory.id))
        await nodes.loadMore()
    }
}

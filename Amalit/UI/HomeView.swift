import SwiftUI
import AmalitKit

/// The signed-in root: a searchable list. Empty query shows the user's
/// memories; an active query (≥ 2 chars, debounced in AppState) shows the
/// matching memories, then the matching nodes.
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @State private var showSignOutConfirmation = false
    @State private var showAccount = false
    @State private var showAbout = false

    var body: some View {
        NavigationStack {
            Group {
                if state.isSearchActive {
                    SearchResultsView(memories: state.memoryMatches, nodes: state.nodeMatches)
                } else {
                    MemoriesListView(memories: state.memories)
                }
            }
            .navigationTitle("Amalit Go")
            .searchable(
                text: Binding(
                    get: { state.searchQuery },
                    set: { state.search($0) }
                ),
                prompt: "Search your memories"
            )
            .navigationDestination(for: Memory.self) { memory in
                MemoryDetailView(memory: memory)
            }
            .navigationDestination(for: AmalitNode.self) { node in
                NodeDetailView(node: node)
            }
            .navigationDestination(isPresented: $showAccount) {
                AccountView()
            }
            .navigationDestination(isPresented: $showAbout) {
                AboutView()
            }
            .toolbar { accountMenu }
            .refreshable { await state.loadAll() }
            .overlay(alignment: .bottom) { errorBanner }
        }
    }

    // MARK: - Toolbar

    private var accountMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let me = state.me {
                    Section(me.displayName) {
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            state.refresh()
                        }
                        Link(destination: AppState.config.portalAppURL) {
                            Label("Open Portal", systemImage: "safari")
                        }
                    }
                }
                // Outside the section above, so account management stays reachable
                // when `me` could not be loaded.
                Button("Account", systemImage: "person.text.rectangle") {
                    showAccount = true
                }
                Button("About", systemImage: "info.circle") {
                    showAbout = true
                }
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    showSignOutConfirmation = true
                }
            } label: {
                avatarLabel
            }
            .confirmationDialog(
                "Sign out of Amalit Go?",
                isPresented: $showSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) { state.signOut() }
            }
        }
    }

    /// Provider avatar when the account has one, SF Symbol placeholder
    /// otherwise (and while the image loads).
    @ViewBuilder
    private var avatarLabel: some View {
        if let avatarUrl = state.me?.avatarUrl, let url = URL(string: avatarUrl) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle")
            }
            .frame(width: 28, height: 28)
            .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle")
        }
    }

    // MARK: - Errors

    @ViewBuilder
    private var errorBanner: some View {
        if let message = state.errorMessage {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.red, in: Capsule())
                .padding(.bottom, 12)
                .onTapGesture { state.errorMessage = nil }
        }
    }
}

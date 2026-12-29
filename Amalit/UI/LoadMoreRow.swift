import SwiftUI
import AmalitKit

/// The last row of a paged list: loads the next page when it comes into view,
/// and offers a retry when that failed. Nothing once the list is complete.
struct LoadMoreRow<Item: Identifiable>: View {
    @ObservedObject var list: PagedList<Item>

    var body: some View {
        if let error = list.error {
            RetryRow(error: error, list: list)
        } else if list.hasMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                // A new identity per page: a row still in view after a short
                // page starts over and asks for the next one.
                .id(list.revision)
                .task { await list.loadMore() }
        }
    }
}

struct RetryRow<Item: Identifiable>: View {
    let error: Error
    let list: PagedList<Item>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
            Button("Try Again") {
                Task { await list.loadMore() }
            }
        }
    }
}

import SwiftUI
import AmalitKit

@main
struct AmalitApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .onOpenURL { url in
                    state.handleOAuthCallback(url)
                }
        }
    }
}

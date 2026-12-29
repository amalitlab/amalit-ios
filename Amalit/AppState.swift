import Foundation
import SwiftUI
import AmalitKit

/// Observable app state backing the iOS UI. Owns auth lifecycle and the
/// loaded data (memories, search results). Ported from amalit-macapp's
/// AppState; deliberately per-app (the state drifts with each UI).
@MainActor
final class AppState: ObservableObject {
    enum AuthState {
        case signedOut
        case signingIn
        case signedIn
    }

    /// This app's identity against the Amalit platform. The redirect scheme
    /// and client name are distinct from the macapp's, so DCR registers (and
    /// the Keychain caches) a separate client id per app.
    ///
    /// Server URLs come from the build flavor (project.yml → Info.plist). All
    /// flavors share one bundle ID (one App Store app), which is also the
    /// callback scheme. The Keychain service is per environment: the cached
    /// DCR client id and the token belong to one server, so a staging build
    /// installed over production (or back) must never pick up the other's.
    /// Production keeps the plain bundle ID, so existing sign-ins survive.
    static let config: AmalitClientConfig = {
        let env = AppEnvironment.current
        let bundleID = Bundle.main.bundleIdentifier ?? "ai.amalit.app"
        return AmalitClientConfig(
            baseURL: env.apiBaseURL,
            callbackScheme: bundleID,
            redirectURI: "\(bundleID)://oauth-callback",
            clientName: env.isProduction ? "Amalit Go for iOS" : "Amalit Go for iOS (\(env.name))",
            keychainService: env.isProduction ? bundleID : "\(bundleID).\(env.name)",
            portalBaseURL: env.portalBaseURL
        )
    }()

    @Published var authState: AuthState = .signedOut
    @Published var me: MeUser?
    let memories = PagedList<Memory>()
    /// The two halves of a search: memories by name, nodes by text.
    let memoryMatches = PagedList<Memory>()
    let nodeMatches = PagedList<AmalitNode>()
    @Published var searchQuery: String = ""
    /// The first page of both search halves is on its way.
    @Published var isSearching = false
    @Published var errorMessage: String?

    private let keychain = KeychainStore(service: AppState.config.keychainService)
    private lazy var oauth = OAuthService(config: AppState.config, keychain: keychain)
    private var searchTask: Task<Void, Never>?

    init() {
        let onError = { [weak self] (error: Error) -> Void in self?.signOutIfUnauthorized(error) }
        memories.onError = onError
        memoryMatches.onError = onError
        nodeMatches.onError = onError
        if keychain.get(.accessToken) != nil {
            authState = .signedIn
            Task { await loadAll() }
        }
    }

    /// Nil when signed out. Detail views fetch through this directly.
    var client: AmalitClient? {
        guard let token = keychain.get(.accessToken) else { return nil }
        return AmalitClient(config: AppState.config, token: token)
    }

    // MARK: - Auth

    func signIn(with provider: OAuthService.LoginProvider) {
        guard authState != .signingIn else { return }
        authState = .signingIn
        errorMessage = nil
        Task {
            do {
                let token = try await oauth.authenticate(loginProvider: provider)
                keychain.set(token, for: .accessToken)
                authState = .signedIn
                await loadAll()
            } catch OAuthService.OAuthError.userCancelled {
                authState = .signedOut
            } catch {
                errorMessage = error.localizedDescription
                authState = .signedOut
            }
        }
    }

    /// Abort an in-flight sign-in. The OAuthService cancel resumes the
    /// authenticate() continuation with userCancelled, which signIn()'s catch
    /// already maps to a clean signed-out state — this just guarantees the
    /// user always has the escape hatch.
    func cancelSignIn() {
        oauth.cancel()
    }

    /// Forward a custom-scheme URL from `.onOpenURL` — completes the email
    /// magic-link sign-in, whose final redirect arrives from the system
    /// browser rather than the in-app auth sheet.
    func handleOAuthCallback(_ url: URL) {
        _ = oauth.handleCallback(url)
    }

    /// Deletes the access token but never the cached DCR client id — losing
    /// it would re-register on next sign-in and burn the DCR rate limit.
    func signOut() {
        keychain.delete(.accessToken)
        searchTask?.cancel()
        me = nil
        memories.reset()
        memoryMatches.reset()
        nodeMatches.reset()
        searchQuery = ""
        isSearching = false
        errorMessage = nil
        authState = .signedOut
    }

    // MARK: - Data loading

    /// Load the user and the first page of memories. Memories already on
    /// screen stay until the new page replaces them.
    func loadAll() async {
        guard let client else { return }
        errorMessage = nil
        memories.start(client.memories(), keepingItems: true)
        async let firstPage: Void = memories.loadMore()
        do {
            let user = try await client.me()
            // The user may have signed out (and in again) meanwhile.
            if client.token == self.client?.token { me = user }
        } catch {
            if client.token == self.client?.token { handle(error) }
        }
        await firstPage
    }

    func refresh() {
        Task { await loadAll() }
    }

    // MARK: - Search (debounced)

    func search(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The search field reports its text again when it loses focus (a tap
        // on a result): keep the results and the pages loaded so far.
        let isUnchanged = trimmed == searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = query
        guard !isUnchanged else { return }
        searchTask?.cancel()
        memoryMatches.reset()
        nodeMatches.reset()
        guard trimmed.count >= 2 else {
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let client else { return }
            memoryMatches.start(client.memories(named: trimmed))
            nodeMatches.start(client.nodes(matching: trimmed))
            // Show both together: memories arriving late would push the nodes
            // down under the user's finger.
            async let memoriesReady: Void = memoryMatches.loadMore()
            async let nodesReady: Void = nodeMatches.loadMore()
            _ = await (memoriesReady, nodesReady)
            guard !Task.isCancelled else { return }
            isSearching = false
        }
    }

    /// True when the current query is long enough to be an active search.
    var isSearchActive: Bool {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    // MARK: - Error handling

    private func handle(_ error: Error) {
        if !signOutIfUnauthorized(error) {
            errorMessage = error.localizedDescription
        }
    }

    /// A rejected token ends the session. Lists show every other error in place.
    @discardableResult
    func signOutIfUnauthorized(_ error: Error) -> Bool {
        guard case AmalitError.unauthorized = error else { return false }
        // signOut() clears errorMessage, so set the message afterwards.
        signOut()
        errorMessage = AmalitError.unauthorized.localizedDescription
        return true
    }
}

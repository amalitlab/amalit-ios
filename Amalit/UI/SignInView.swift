import SwiftUI
import AmalitKit

/// The signed-out screen: app mark, one-line pitch, and the sign-in button.
/// The explanatory line matters for App Review optics (guideline 5.1.1 —
/// the auth wall shouldn't look arbitrary).
struct SignInView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            // The round mark ships with its own circular alpha edge — no clip.
            Image("AmalitMark")
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)

            Text("Amalit Go")
                .font(.largeTitle.bold())

            Text("My memory. Secure. Any AI.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Spacer()

            if state.authState == .signingIn {
                VStack(spacing: 12) {
                    ProgressView("Signing in…")
                    // Always an exit: even if the auth sheet failed to present
                    // (App Review 2.1(a), iPad), the user is never stuck here.
                    Button("Cancel") {
                        state.cancelSignIn()
                    }
                    .font(.subheadline)
                }
                .padding(.bottom, 8)
            } else {
                // One button per identity provider — the server's authorize
                // page routes its unauthenticated leg by login_provider, so
                // the choice must happen here, before the web sheet opens.
                VStack(spacing: 10) {
                    // Black in light mode, white in dark mode: the styles Apple
                    // allows for its own sign-in button, not our accent color.
                    providerButton("Continue with Apple", provider: .apple, symbol: "apple.logo")
                        .tint(.primary)
                    providerButton("Continue with GitHub", provider: .github, asset: "GitHubMark")
                    providerButton("Continue with Google", provider: .google, asset: "GoogleMark")
                    providerButton("Continue with Email", provider: .email, symbol: "envelope")
                }
            }

            Text("Sign in with your Amalit account to search your memories.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            // Markdown links render tappable; shown pre-sign-in because
            // signing in can create the account (App Review optics).
            Text("By continuing you agree to the [Terms of Service](https://docs.amalit.ai/legal/terms/) and [Privacy Statement](https://docs.amalit.ai/legal/privacy/).")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)

            if let message = state.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Spacer().frame(height: 24)
        }
        .padding(.horizontal, 32)
    }

    private func providerButton(
        _ title: String,
        provider: OAuthService.LoginProvider,
        symbol: String? = nil,
        asset: String? = nil
    ) -> some View {
        Button {
            state.signIn(with: provider)
        } label: {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                } else if let asset {
                    // White brand glyphs generated from the portal's SVGs.
                    // Rendered as templates so they follow the label color.
                    Image(asset)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                }
                Text(title)
            }
            .font(.headline)
            // White in light mode, black in dark mode: every button background
            // is light in dark mode, where the default white label washes out.
            .foregroundStyle(Color(.systemBackground))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
    }
}

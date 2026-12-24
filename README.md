# Amalit for iOS

Native iOS client for the [Amalit](https://amalit.ai) knowledge-memory
platform. v1 scope: sign in with your Amalit account and search across your
memories.

## Layout

- `Amalit/` — the app target (SwiftUI, iOS 17+).
- `AmalitKit/` — shared Swift package with the Amalit client stack (OAuth 2.1
  PKCE sign-in, Keychain storage, GraphQL client). Also consumed by
  [amalit-macapp](../amalit-macapp) via a local path dependency.
- `project.yml` — [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec; the
  `.xcodeproj` is generated and gitignored.

## Building

```bash
brew install xcodegen        # once
xcodegen generate
xcodebuild -project AmalitIOS.xcodeproj -scheme Amalit \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build
```

Or open `AmalitIOS.xcodeproj` in Xcode and run.

## Auth

The app signs in via Amalit's OAuth 2.1 authorization server
(`api-us.amalit.ai`, the US server): discovery → dynamic client registration (client id
cached in the Keychain) → PKCE S256 authorization in an
`ASWebAuthenticationSession` (provider choice: Apple, GitHub, or Google) →
token exchange. The issued `hdr_user_*` key is a long-lived bearer stored in
the Keychain; there is no refresh token — a 401 drops the app back to
signed-out.

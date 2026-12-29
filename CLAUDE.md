# Agent dev guide — amalit-ios

This is Amalit Go, the native iOS application for the Amalit platform (SwiftUI, iOS 17+).
"Amalit Go" is the app's name; "Amalit" is the platform (account, portal, server), so text
about those keeps "Amalit". The targets, schemes and bundle ID keep their old names.

## Use of Amalit

Amalit is this project's institutional memory — assume it covers things that aren't
obvious from code alone (past incidents, decisions whose rationale isn't in the code,
conventions baked into several places). Relevant memories:

- `hrn:mem:hadronmemory.com:amalit-go` — both mobile apps: releases, store review, shared decisions
- `hrn:mem:hadronmemory.com:hadron-ios` — memory for the Amalit iOS app
- `hrn:mem:hadronmemory.com:hadron-macapp` — the macOS app (shares AmalitKit)
- `hrn:mem:hadronmemory.com:dev` — findings, conventions, ops, tasks (the routing index)
- `hrn:mem:hadronmemory.com:specs` — product specs (loc-as-citation; `amalit spec …`)
- `hrn:mem:hadronmemory.com:hadron-server` — Amalit's server/backend

**Hadron names here are correct — don't rename them.** The platform is now Amalit, but
the `hrn:` URNs, `hadronmemory.com`, the `hadron_*` MCP tools and the memory slugs keep
their Hadron names for now; only the CLI moved (`hadron` → `amalit` in v2.0.0). See
https://docs.amalit.ai/how-to/move-from-hadron-to-amalit/.

(1) **Query Amalit before reading project code.** For the topics, entities, and decision
areas in a request, run `hadron_find_nodes` first, then `hadron_get_node` on promising hits.
Cite node `loc` values when you reference what you found.

(2) Call `hadron_get_node` with `urn: "hrn:node:hadronmemory.com:dev:instructions"` to load
the project introduction (what Amalit is, URN grammar, the platform-specs corpus, core
architecture). Read it once per session.

(3) At the start of **every change** — before drafting a plan — call `hadron_get_node` with
`urn: "hrn:node:hadronmemory.com:dev:preflight"`. It's a symptom-to-pattern routing
index into the findings, conventions, and ops branches.

(4) When a non-obvious finding emerges — a convention you discovered, a gotcha you hit, a
node that turned out to be wrong — capture, fix, or delete it immediately via
`hadron_create_node` / `hadron_update_node` (don't batch to end-of-session; context decays).

## Build & run

```bash
xcodegen generate      # project.yml → AmalitIOS.xcodeproj (gitignored)
xcodebuild -project AmalitIOS.xcodeproj -scheme Amalit \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build
(cd AmalitKit && swift test)   # client unit tests; stubbed, no network
```

**Flavors** (one target and one bundle ID, `ai.amalit.app` = one App Store Connect app;
picked by scheme; values in `project.yml` → `settings.configs`, read at runtime by
`Amalit/AppEnvironment.swift` from Info.plist):

| Scheme | Configs | API / portal | Keychain service |
|---|---|---|---|
| `Amalit` | Debug/Release Production | `api-us.amalit.ai` / `us.amalit.ai` | `ai.amalit.app` |
| `Amalit Staging` | Debug/Release Staging | `amalit-staging-api.baragaun.com` / `amalit-staging.baragaun.com` | `ai.amalit.app.staging` |

Staging builds go to TestFlight testers only — never submit one for App Store review.
Build numbers (`CURRENT_PROJECT_VERSION`) are shared, so every upload of either flavor
needs a new one. Add or change an environment in `project.yml` only — never hard-code a host in Swift.

## TestFlight / App Store upload

```bash
xcodebuild -project AmalitIOS.xcodeproj -scheme Amalit \
  -destination 'generic/platform=iOS' -archivePath .build/Amalit.xcarchive \
  archive CODE_SIGNING_ALLOWED=NO
xcodebuild -exportArchive -archivePath .build/Amalit.xcarchive \
  -exportOptionsPlist ExportOptions.plist -allowProvisioningUpdates
```

The archive is deliberately UNSIGNED: automatic dev-signing at archive time
fails when the team has no registered devices, while the export step
cloud-signs with the distribution identity (Xcode account or ASC API key)
and uploads directly (`destination: upload` in ExportOptions.plist). Bump
`CURRENT_PROJECT_VERSION` in project.yml before each upload.

## Things to know

- **AmalitKit** (`AmalitKit/`) holds the shared client stack (OAuth, Keychain,
  GraphQL). amalit-macapp consumes it via a `../amalit-ios/AmalitKit` path
  dependency — a change here must keep the macapp building
  (`cd ../amalit-macapp && swift build`).
- **Bundle ID** is `ai.amalit.app` for every flavor; the same string is the OAuth
  callback scheme (`ai.amalit.app://oauth-callback`). The Keychain service is per
  environment (`AppState.config`): the cached DCR client id is server-specific, so
  sharing it across flavors breaks sign-in after switching builds. Changing the
  bundle ID makes a new App Store Connect app record and signs every user out, so don't.
- **Swift 5 language mode** on purpose (matches amalit-macapp): UI-driven,
  single-actor design; migrate both apps + kit to Swift 6 mode together.
- **OAuth contract** (spec `cor:aut:030:01`): `resource=<base>/mcp` is REQUIRED
  on both `/oauth/authorize` and `/oauth/token`; the DCR client id is cached in
  the Keychain and must survive sign-out (10/min rate limit); the issued
  `hdr_user_*` key never expires — a GraphQL 401 means revoked → sign out.
- **findNodes keyword mode parses a boolean grammar** — free-form input goes
  through `AmalitClient.literalSafeQuery` (quoted-phrase fallback), never raw.
- **Optional GraphQL variables must be OMITTED, not null** — `AmalitClient.run`
  strips nil/NSNull variables; don't bypass it.

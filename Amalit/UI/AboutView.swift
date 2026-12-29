import SwiftUI

/// About screen: version, links to the portal, and the legal documents
/// App Review expects to be reachable in-app.
struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image("AmalitMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 64, height: 64)
                    Text("Amalit Go")
                        .font(.title3.bold())
                    Text("Version \(Self.version) (\(Self.build))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                Link(destination: AppState.config.portalBaseURL) {
                    Label("amalit.ai", systemImage: "globe")
                }
                Link(destination: URL(string: "https://docs.amalit.ai")!) {
                    Label("Documentation", systemImage: "book")
                }
            }

            Section("Legal") {
                Link(destination: URL(string: "https://docs.amalit.ai/legal/privacy/")!) {
                    Label("Privacy Statement", systemImage: "hand.raised")
                }
                Link(destination: URL(string: "https://docs.amalit.ai/legal/terms/")!) {
                    Label("Terms of Service", systemImage: "doc.text")
                }
            }

            Section {
                Text("© 2026 Baragaun, Inc.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }
}

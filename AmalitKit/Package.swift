// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AmalitKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "AmalitKit", targets: ["AmalitKit"])
    ],
    targets: [
        .target(
            name: "AmalitKit",
            swiftSettings: [
                // The consuming apps are UI-driven and single-actor by design;
                // Swift 5 mode keeps the concurrency checking pragmatic.
                // Migrate to Swift 6 mode together with both apps.
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "AmalitKitTests",
            dependencies: ["AmalitKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

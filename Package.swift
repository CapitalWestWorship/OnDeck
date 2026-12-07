// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OnDeck",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "OnDeck",
            path: "Sources/OnDeck",
            linkerSettings: [
                .linkedFramework("CoreMIDI")
            ]
        )
    ]
)

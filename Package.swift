// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VibeAirbag",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "VibeAirbag",
            path: "Sources/VibeAirbag",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Network"),
                .linkedFramework("UserNotifications"),
            ]
        )
    ],
    swiftLanguageModes: [.v6]
)

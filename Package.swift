// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sunmao",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Sunmao",
            path: "Sources/Sunmao",
            swiftSettings: [
                // JavaScriptCore, Carbon hot keys, event taps and FSEvents are
                // C callback APIs with their own threading rules. Swift 5 mode
                // keeps that code readable; isolation is documented per type.
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

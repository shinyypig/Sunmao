// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sunmao",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Sunmao",
            path: "Sources/Sunmao"
        )
    ]
)

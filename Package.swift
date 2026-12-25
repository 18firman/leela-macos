// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Leela",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "FMStatsApp",
            path: "Sources/FMStatsApp"
        )
    ]
)

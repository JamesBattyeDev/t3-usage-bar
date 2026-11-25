// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "T3UsageBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "T3UsageBar", path: "Sources/T3UsageBar")
    ]
)

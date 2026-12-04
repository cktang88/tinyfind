// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FileSearch",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SearchCore"),
        .executableTarget(name: "FileSearch", dependencies: ["SearchCore"]),
        .executableTarget(name: "fsbench", dependencies: ["SearchCore"], path: "Sources/Bench"),
        .executableTarget(name: "fscheck", dependencies: ["SearchCore"], path: "Sources/Checks"),
    ],
    swiftLanguageModes: [.v5]
)

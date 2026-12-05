// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TinyFind",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SearchCore"),
        .executableTarget(name: "TinyFind", dependencies: ["SearchCore"]),
        .executableTarget(name: "fsbench", dependencies: ["SearchCore"], path: "Sources/Bench"),
        .executableTarget(name: "fseval", dependencies: ["SearchCore"], path: "Sources/Eval"),
        .executableTarget(name: "fscheck", dependencies: ["SearchCore"], path: "Sources/Checks"),
    ],
    swiftLanguageModes: [.v5]
)

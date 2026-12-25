// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "tinycast-safari",
    platforms: [.macOS(.v26)],
    targets: [
        // AppleScript only runs on the main thread, so that is where everything runs.
        .executableTarget(name: "Safari", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "SafariTests", dependencies: ["Safari"], path: "tests/SafariTests"),
    ]
)

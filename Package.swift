// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "iNetflix",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Playback"),
        .executableTarget(name: "iNetflix", dependencies: ["Playback"]),
        .testTarget(name: "PlaybackTests", dependencies: ["Playback"]),
        .testTarget(name: "iNetflixTests", dependencies: ["iNetflix"])
    ]
)

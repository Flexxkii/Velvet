// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Velvet",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Playback"),
        .executableTarget(name: "Velvet", dependencies: ["Playback"]),
        .testTarget(name: "PlaybackTests", dependencies: ["Playback"]),
        .testTarget(name: "VelvetTests", dependencies: ["Velvet"])
    ]
)

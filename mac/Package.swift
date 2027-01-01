// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Keyframe",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Keyframe"),
        .testTarget(name: "KeyframeTests", dependencies: ["Keyframe"]),
    ]
)

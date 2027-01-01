// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Afterkey",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Afterkey"),
        .testTarget(name: "AfterkeyTests", dependencies: ["Afterkey"]),
    ]
)

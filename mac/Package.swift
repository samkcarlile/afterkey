// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Afterkey",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../kit")],
    targets: [
        .executableTarget(name: "Afterkey", dependencies: [.product(name: "AfterkeyKit", package: "kit")]),
        .testTarget(name: "AfterkeyTests", dependencies: ["Afterkey", .product(name: "AfterkeyKit", package: "kit")]),
    ]
)

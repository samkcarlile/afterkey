// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AfterkeyKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "AfterkeyKit", targets: ["AfterkeyKit"])],
    targets: [
        .target(name: "AfterkeyKit"),
        .executableTarget(name: "afterkey", dependencies: ["AfterkeyKit"]),
        .testTarget(name: "AfterkeyKitTests", dependencies: ["AfterkeyKit"])
    ]
)

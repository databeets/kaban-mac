// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KabanCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "KabanCore", targets: ["KabanCore"])
    ],
    targets: [
        .target(name: "KabanCore"),
        .testTarget(name: "KabanCoreTests", dependencies: ["KabanCore"]),
    ],
    swiftLanguageModes: [.v6]
)

// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Lamawacht",
    platforms: [.macOS(.v27)],
    targets: [
        .target(name: "LamawachtCore"),
        .executableTarget(name: "Lamawacht", dependencies: ["LamawachtCore"]),
        .testTarget(name: "LamawachtCoreTests", dependencies: ["LamawachtCore"]),
    ],
    swiftLanguageModes: [.v6]
)

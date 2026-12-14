// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Kernest",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "VMCore"),
        .executableTarget(name: "Kernest", dependencies: ["VMCore"]),
        .executableTarget(name: "KernestCLI", dependencies: ["VMCore"]),
        .executableTarget(name: "Smoke", dependencies: ["VMCore"]),
        .testTarget(name: "VMCoreTests", dependencies: ["VMCore"])
    ]
)

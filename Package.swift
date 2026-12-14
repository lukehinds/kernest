// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Kernest",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.3.0")
    ],
    targets: [
        .target(name: "VMCore"),
        .target(name: "Provisioning", dependencies: ["VMCore", "Yams"]),
        .executableTarget(name: "Kernest", dependencies: ["VMCore"]),
        .executableTarget(name: "KernestCLI", dependencies: ["VMCore", "Provisioning"]),
        .executableTarget(name: "Smoke", dependencies: ["VMCore"]),
        .testTarget(name: "VMCoreTests", dependencies: ["VMCore", "Provisioning"])
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RSVPCore",
    platforms: [.macOS("26.4")],
    products: [
        .library(name: "RSVPCore", targets: ["RSVPCore"]),
        .executable(name: "chunk-comparison", targets: ["ChunkComparison"]),
    ],
    targets: [
        .target(
            name: "RSVPCore",
            resources: [.copy("Resources/BudouX")]
        ),
        .executableTarget(
            name: "ChunkComparison",
            dependencies: ["RSVPCore"]
        ),
        .testTarget(
            name: "RSVPCoreTests",
            dependencies: ["RSVPCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

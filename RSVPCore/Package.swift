// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RSVPCore",
    platforms: [.macOS("26.4")],
    products: [
        .library(name: "RSVPCore", targets: ["RSVPCore"]),
    ],
    targets: [
        .target(
            name: "RSVPCore",
            resources: [.copy("Resources/BudouX")]
        ),
        .testTarget(
            name: "RSVPCoreTests",
            dependencies: ["RSVPCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

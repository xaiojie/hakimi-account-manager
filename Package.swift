// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AntigravityLite",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AntigravityCore", targets: ["AntigravityCore"]),
        .executable(name: "AntigravityLite", targets: ["AntigravityLite"])
    ],
    targets: [
        .target(
            name: "AntigravityCore",
            path: "Sources/AntigravityCore"
        ),
        .executableTarget(
            name: "AntigravityLite",
            dependencies: ["AntigravityCore"],
            path: "Sources/AntigravityLite",
            resources: [
                .copy("Resources")
            ]
        ),
        .testTarget(
            name: "AntigravityCoreTests",
            dependencies: ["AntigravityCore"],
            path: "Tests/AntigravityCoreTests"
        )
    ]
)

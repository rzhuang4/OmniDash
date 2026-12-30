// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OmniDashCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OmniDashCore",
            targets: ["OmniDashCore"]
        )
    ],
    targets: [
        .target(
            name: "OmniDashCore",
            path: "Sources/OmniDashCore"
        ),
        .testTarget(
            name: "OmniDashCoreTests",
            dependencies: ["OmniDashCore"],
            path: "Tests/OmniDashCoreTests"
        )
    ]
)

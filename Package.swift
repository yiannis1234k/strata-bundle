// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Strata",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "StrataCore",
            targets: ["StrataCore"]
        ),
        .executable(
            name: "Strata",
            targets: ["StrataApp"]
        )
    ],
    targets: [
        .target(
            name: "StrataCore",
            path: "Sources/StrataCore"
        ),
        .executableTarget(
            name: "StrataApp",
            dependencies: ["StrataCore"],
            path: "Sources/StrataApp"
        ),
        .testTarget(
            name: "StrataCoreTests",
            dependencies: ["StrataCore"],
            path: "Tests/StrataCoreTests"
        )
    ]
)

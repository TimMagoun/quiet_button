// swift-tools-version: 6.0
import PackageDescription

// CLT-only build; scripts/build.sh assembles a signed .app (see README.md).
let package = Package(
    name: "QuietButton",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "QuietButton", targets: ["QuietButton"]),
    ],
    targets: [
        .target(
            name: "QuietButtonCore",
            path: "Sources/QuietButtonCore"
        ),
        .executableTarget(
            name: "QuietButton",
            dependencies: ["QuietButtonCore"],
            path: "Sources/QuietButton"
        ),
        .testTarget(
            name: "QuietButtonTests",
            dependencies: ["QuietButtonCore"],
            path: "Tests/QuietButtonTests"
        ),
    ]
)

// swift-tools-version: 6.0
import PackageDescription

// CLT-only build (no Xcode.app on this machine). The executable target is
// assembled into a signed .app bundle by scripts/build.sh; see README.md.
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

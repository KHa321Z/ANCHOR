// swift-tools-version:5.9
// AnchorCore: the guidance logic. Foundation only, so it builds and is tested
// on Linux (AGENTS.md Section 7). The iOS app links it as a local package.
// anchor-validate: the graph validator as a command (CORE-02).
import PackageDescription

let package = Package(
    name: "AnchorCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "AnchorCore", targets: ["AnchorCore"]),
        .executable(name: "anchor-validate", targets: ["AnchorValidate"]),
    ],
    targets: [
        .target(name: "AnchorCore"),
        .executableTarget(name: "AnchorValidate", dependencies: ["AnchorCore"]),
        .testTarget(name: "AnchorCoreTests", dependencies: ["AnchorCore"]),
        .testTarget(name: "AnchorValidateTests", dependencies: ["AnchorValidate", "AnchorCore"]),
    ]
)

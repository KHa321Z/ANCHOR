// swift-tools-version:5.9
// AnchorCore: the guidance logic. Foundation only, so it builds and is tested
// on Linux (AGENTS.md Section 7). The iOS app links it as a local package.
import PackageDescription

let package = Package(
    name: "AnchorCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "AnchorCore", targets: ["AnchorCore"]),
    ],
    targets: [
        .target(name: "AnchorCore"),
        .testTarget(name: "AnchorCoreTests", dependencies: ["AnchorCore"]),
    ]
)

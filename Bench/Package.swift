// swift-tools-version: 6.4
import PackageDescription

// Baseline benchmark: the same work done with Terasering and with the usual alternatives. Kept out of the library
// package. It builds the library from the parent directory. See scripts/bench-linux.sh and docs/RESULTS.md, section 9.
let package = Package(
    name: "TeraseringBench",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "swift-terasering", path: "..")],
    targets: [
        .executableTarget(
            name: "Bench",
            dependencies: [.product(name: "Terasering", package: "swift-terasering")],
            path: "Sources/Bench"
        ),
    ],
    swiftLanguageModes: [.v6]
)

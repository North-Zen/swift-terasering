// swift-tools-version: 6.4
import PackageDescription

// Measurement harness for the zero-ARC check. Kept out of the library package so that users of Terasering
// do not get an extra executable target. It builds the library from the parent directory.
let package = Package(
    name: "TeraseringHarness",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "swift-terasering", path: "..")],
    targets: [
        .executableTarget(
            name: "HotLoop",
            dependencies: [.product(name: "Terasering", package: "swift-terasering")],
            path: "Sources/HotLoop"
        ),
    ],
    swiftLanguageModes: [.v6]
)

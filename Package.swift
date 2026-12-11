// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Terasering",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Terasering", targets: ["Terasering"]),
    ],
    targets: [
        .target(
            name: "Terasering",
            path: "Sources/Terasering"
        ),
        // Measurement harness for the zero-ARC check. Not a product of the package.
        .executableTarget(
            name: "HotLoop",
            dependencies: ["Terasering"],
            path: "Sources/HotLoop"
        ),
        .testTarget(
            name: "TeraseringTests",
            dependencies: ["Terasering"],
            path: "Tests/TeraseringTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

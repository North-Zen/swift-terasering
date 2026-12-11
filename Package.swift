// swift-tools-version: 6.0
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
        .testTarget(
            name: "TeraseringTests",
            dependencies: ["Terasering"],
            path: "Tests/TeraseringTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

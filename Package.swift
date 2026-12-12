// swift-tools-version: 6.4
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
            path: "Sources/Terasering",
            // Lifetime dependencies (`@_lifetime`) are how the compiler ties a span to the arena it borrows from.
            // The feature is still experimental in Swift 6.4.3 (Measured: the build fails without it), see docs/STABILITY.md.
            swiftSettings: [.enableExperimentalFeature("Lifetimes"), .strictMemorySafety()]
        ),
        .testTarget(
            name: "TeraseringTests",
            dependencies: ["Terasering"],
            path: "Tests/TeraseringTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

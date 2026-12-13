// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Terasering",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Terasering", targets: ["Terasering"]),
        // `swift package terasering-check` in a client: fails on `@preconcurrency import Terasering` (docs/SAFETY.md).
        .plugin(name: "TeraseringCheck", targets: ["TeraseringCheck"]),
    ],
    targets: [
        .target(
            name: "Terasering",
            path: "Sources/Terasering",
            // Lifetime dependencies (`@_lifetime`) are how the compiler ties a span to the arena it borrows from.
            // The feature is still experimental in Swift 6.4.3 (Measured: the build fails without it), see docs/STABILITY.md.
            // `Extern` lets Block.swift declare `posix_memalign` and `free` with `@_extern(c)` for Embedded Swift on a
            // target with no C library module (scripts/check-embedded.sh). It is used only in that build.
            swiftSettings: [
                .enableExperimentalFeature("Lifetimes"), .enableExperimentalFeature("Extern"), .strictMemorySafety(),
            ]
        ),
        .plugin(
            name: "TeraseringCheck",
            capability: .command(intent: .custom(
                verb: "terasering-check",
                description: "Fail if a Swift file imports Terasering with @preconcurrency")),
            path: "Plugins/TeraseringCheck"
        ),
        .testTarget(
            name: "TeraseringTests",
            dependencies: ["Terasering"],
            path: "Tests/TeraseringTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

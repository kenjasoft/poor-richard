// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PoorRichard",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PoorRichardCore", targets: ["PoorRichardCore"]),
        .library(name: "PoorRichardStore", targets: ["PoorRichardStore"]),
    ],
    targets: [
        // Pure rules. No I/O, no system clock reads outside `SystemTime`.
        .target(name: "PoorRichardCore"),
        // Saves the state. The daemon-backed store of Phase 4 also goes here.
        .target(name: "PoorRichardStore", dependencies: ["PoorRichardCore"]),
        // Fake clock and seeded random numbers. DEBUG builds only.
        .target(name: "PoorRichardTestSupport", dependencies: ["PoorRichardCore"]),
        .testTarget(name: "PoorRichardCoreTests", dependencies: ["PoorRichardCore", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardStoreTests", dependencies: ["PoorRichardStore", "PoorRichardTestSupport"]),
    ],
    swiftLanguageModes: [.v6]
)

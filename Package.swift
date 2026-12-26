// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PoorRichard",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PoorRichardCore", targets: ["PoorRichardCore"]),
        .library(name: "PoorRichardStore", targets: ["PoorRichardStore"]),
        .executable(name: "PoorRichard", targets: ["PoorRichard"]),
    ],
    targets: [
        // Pure rules. No I/O, no system clock reads outside `SystemTime`.
        .target(name: "PoorRichardCore"),
        // Saves the state. The daemon-backed store of Phase 4 also goes here.
        .target(name: "PoorRichardStore", dependencies: ["PoorRichardCore"]),
        // Fake clock and seeded random numbers. DEBUG builds only.
        .target(name: "PoorRichardTestSupport", dependencies: ["PoorRichardCore"]),
        // The user interface and the user-level system access. It is a library, so tests can use it.
        .target(name: "PoorRichardApp", dependencies: ["PoorRichardCore", "PoorRichardStore", "PoorRichardTestSupport"]),
        .executableTarget(name: "PoorRichard", dependencies: ["PoorRichardApp"]),
        .testTarget(name: "PoorRichardCoreTests", dependencies: ["PoorRichardCore", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardStoreTests", dependencies: ["PoorRichardStore", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardAppTests", dependencies: ["PoorRichardApp", "PoorRichardTestSupport"]),
    ],
    swiftLanguageModes: [.v6]
)

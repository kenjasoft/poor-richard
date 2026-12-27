// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PoorRichard",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PoorRichardCore", targets: ["PoorRichardCore"]),
        .library(name: "PoorRichardStore", targets: ["PoorRichardStore"]),
        .executable(name: "PoorRichard", targets: ["PoorRichard"]),
        .executable(name: "poorrichardd", targets: ["poorrichardd"]),
    ],
    targets: [
        // Pure rules. No I/O, no system clock reads outside `SystemTime`.
        .target(name: "PoorRichardCore"),
        // The reward cards: index, downloads, license checks, chess rules, and the collection.
        .target(name: "PoorRichardContent", dependencies: ["PoorRichardCore"]),
        // Makes the files in `Content`. It is not part of the app.
        .executableTarget(name: "BuildContent", dependencies: ["PoorRichardContent"], path: "tools/BuildContent"),
        // Saves the state and the notes to files.
        .target(name: "PoorRichardStore", dependencies: ["PoorRichardCore"]),
        // System access that the app and the daemon share: power events, clocks, messages.
        .target(name: "PoorRichardSystem", dependencies: ["PoorRichardCore"]),
        // Fake clock and seeded random numbers. DEBUG builds only.
        .target(name: "PoorRichardTestSupport", dependencies: ["PoorRichardCore"]),
        // The logic of the root daemon. It is a library, so tests can use it.
        .target(name: "PoorRichardDaemon", dependencies: ["PoorRichardCore", "PoorRichardStore", "PoorRichardSystem"]),
        .executableTarget(name: "poorrichardd", dependencies: ["PoorRichardDaemon"]),
        // The user interface and the user-level system access. It is a library, so tests can use it.
        .target(name: "PoorRichardApp", dependencies: ["PoorRichardCore", "PoorRichardContent", "PoorRichardStore", "PoorRichardSystem", "PoorRichardTestSupport"]),
        .executableTarget(name: "PoorRichard", dependencies: ["PoorRichardApp"]),
        .testTarget(name: "PoorRichardCoreTests", dependencies: ["PoorRichardCore", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardContentTests", dependencies: ["PoorRichardContent", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardStoreTests", dependencies: ["PoorRichardStore", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardDaemonTests", dependencies: ["PoorRichardDaemon", "PoorRichardTestSupport"]),
        .testTarget(name: "PoorRichardAppTests", dependencies: ["PoorRichardApp", "PoorRichardTestSupport"]),
    ],
    swiftLanguageModes: [.v6]
)

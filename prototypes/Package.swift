// swift-tools-version: 6.2
// Phase 0 feasibility prototypes. Throwaway code: nothing here ships in the app.
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "PoorRichardProbes",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "ProbeShared", swiftSettings: v5),
        .executableTarget(name: "PRProbe", dependencies: ["ProbeShared"], swiftSettings: v5),
        .executableTarget(name: "prprobed", dependencies: ["ProbeShared"], swiftSettings: v5),
    ]
)

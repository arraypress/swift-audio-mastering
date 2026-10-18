// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "swift-audio-mastering",
    // AVFoundation and Accelerate only, like swift-audio-forge: nothing here
    // leans on a recent framework, so a CLI over it runs on whatever the user has.
    platforms: [
        .macOS(.v14), .iOS(.v17)
    ],
    products: [
        .library(name: "AudioMastering", targets: ["AudioMastering"]),
    ],
    dependencies: [
        // AudioTimbre: the file decoder and the stereo correlation muse already
        // uses, rather than a second copy of either.
        .package(url: "https://github.com/arraypress/swift-media-kit.git", from: "0.1.0"),
        // Test media with known ground truth (click, tone, noise), for the tests only.
        .package(url: "https://github.com/arraypress/swift-fixture-kit.git", from: "0.1.1"),
    ],
    targets: [
        .target(
            name: "AudioMastering",
            dependencies: [.product(name: "AudioTimbre", package: "swift-media-kit")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "AudioMasteringTests",
            dependencies: ["AudioMastering", .product(name: "FixtureKit", package: "swift-fixture-kit")]
        ),
    ]
)

// Swift 7's import rule, today: a file must import every module whose members
// it uses, rather than leaning on another file's imports.
for target in package.targets where target.type != .system && target.type != .binary && target.type != .plugin {
    target.swiftSettings = (target.swiftSettings ?? []) + [.enableUpcomingFeature("MemberImportVisibility")]
}

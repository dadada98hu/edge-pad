// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EdgePadCore",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "EdgePadCore",
            targets: ["EdgePadCore"]
        )
    ],
    targets: [
        .target(
            name: "EdgePadCore",
            path: "Sources/EdgePadCore",
            resources: [
                .process("PrivacyInfo.xcprivacy"),
                .process("Resources")
            ],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
                .enableUpcomingFeature("MemberImportVisibility")
            ]
        ),
        .testTarget(
            name: "EdgePadCoreTests",
            dependencies: ["EdgePadCore"],
            path: "Tests/EdgePadCoreTests"
        )
    ]
)

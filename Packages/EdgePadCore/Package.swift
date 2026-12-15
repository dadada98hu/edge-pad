// swift-tools-version: 6.0
import PackageDescription

#if os(macOS)
let coreResources: [Resource] = [
    .process("PrivacyInfo.xcprivacy"),
    .process("Resources")
]
let coreExcludes: [String] = []
#else
let coreResources: [Resource] = []
let coreExcludes: [String] = [
    "PrivacyInfo.xcprivacy",
    "Resources"
]
#endif

let package = Package(
    name: "EdgePadCore",
    defaultLocalization: "en",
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
            exclude: coreExcludes,
            resources: coreResources,
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
                .enableUpcomingFeature("MemberImportVisibility")
            ]
        ),
        .testTarget(
            name: "EdgePadCoreTests",
            dependencies: ["EdgePadCore"],
            path: "Tests/EdgePadCoreTests",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
                .enableUpcomingFeature("MemberImportVisibility")
            ]
        )
    ]
)

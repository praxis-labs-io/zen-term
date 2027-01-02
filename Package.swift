// swift-tools-version: 6.2
import PackageDescription

// Tools 6.2 is for `.treatAllWarnings`, `.defaultIsolation` and `@concurrent`.
let swift5 = SwiftSetting.swiftLanguageMode(.v5)

// Swift 6 language mode turns these on and rejects the flag, so they stay off a target in that mode.
let swift6ModeDefaults: [SwiftSetting] = [
    .enableUpcomingFeature("DisableOutwardActorInference"),
    .enableUpcomingFeature("GlobalActorIsolatedTypesUsability"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
    .enableUpcomingFeature("IsolatedDefaultValues"),
]

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

// Swift 5 mode reports an isolation violation as a warning at most, so bin/check-warnings fails the gate on any warning.
let warningsAsErrors: [SwiftSetting] =
    [
        swift5,
        .treatAllWarnings(as: .error),
    ] + swift6ModeDefaults + approachableConcurrency

let swift6: [SwiftSetting] =
    [
        .swiftLanguageMode(.v6),
        .treatAllWarnings(as: .error),
    ] + approachableConcurrency

let package = Package(
    name: "ZenTerm",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ZenTerm", targets: ["ZenTermMain"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(path: "core/ZenTermCore"),
    ],
    targets: [
        .binaryTarget(
            name: "GhosttyKit",
            path: "Frameworks/GhosttyKit.xcframework"
        ),
        .target(
            name: "TerminalKit",
            dependencies: [
                "GhosttyKit",
                "AppLog",
                "ControlProtocol",
                "ServerKit",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Sources/TerminalKit",
            resources: [
                .copy("Resources/ghostty-resources"),
            ],
            swiftSettings: warningsAsErrors,
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("IOSurface"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("Security"),
            ]
        ),
        .target(
            name: "PageKit",
            dependencies: [
                "ControlProtocol",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Sources/PageKit",
            swiftSettings: warningsAsErrors,
            linkerSettings: [.linkedFramework("WebKit")]
        ),
        .target(
            name: "AppLog",
            path: "cli/Sources/AppLog",
            swiftSettings: swift6
        ),
        .target(
            name: "PaneKit",
            dependencies: [
                "TerminalKit",
                "PageKit",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Sources/PaneKit",
            swiftSettings: swift6
        ),
        .target(
            name: "ServerKit",
            dependencies: [
                "AppLog",
                "ControlProtocol",
                "Digests",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "cli/Sources/ServerKit",
            swiftSettings: warningsAsErrors
        ),
        .target(
            name: "TabKit",
            dependencies: [
                .product(name: "ZenTermCore", package: "ZenTermCore")
            ],
            path: "apps/macos/Sources/TabKit",
            swiftSettings: swift6
        ),
        .target(
            name: "LayoutKit",
            dependencies: [
                "AppLog",
                "ControlProtocol",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "cli/Sources/LayoutKit",
            swiftSettings: swift6
        ),
        .target(
            name: "WorktreeKit",
            dependencies: [
                "AppLog",
                "Digests",
                "ServerKit",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "cli/Sources/WorktreeKit",
            swiftSettings: warningsAsErrors
        ),
        .target(
            name: "ControlProtocol",
            dependencies: [
                .product(name: "ZenTermCore", package: "ZenTermCore")
            ],
            path: "cli/Sources/ControlProtocol",
            swiftSettings: swift6
        ),
        .target(
            name: "Digests",
            path: "cli/Sources/Digests",
            swiftSettings: swift6
        ),
        .target(
            name: "AgentSetup",
            dependencies: ["Digests"],
            path: "cli/Sources/AgentSetup",
            resources: [.copy("Shared"), .copy("Claude"), .copy("Pi"), .copy("Agy"), .copy("Pages")],
            swiftSettings: swift6
        ),
        // A library, because SwiftPM orders no shared test target after an executable's module.
        .target(
            name: "ZenTerm",
            dependencies: [
                "TerminalKit", "ServerKit", "PaneKit", "TabKit", "LayoutKit", "AppLog", "ControlProtocol", "AgentSetup",
                "WorktreeKit", "PageKit",
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Sources/ZenTerm",
            resources: [
                .copy("Resources"),
                .copy("../../../../core/assets"),
                .copy("Themes"),
            ],
            swiftSettings: warningsAsErrors + [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(
            name: "ZenTermMain",
            dependencies: ["ZenTerm"],
            path: "apps/macos/Sources/ZenTermMain",
            swiftSettings: warningsAsErrors + [.defaultIsolation(MainActor.self)],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .executableTarget(
            name: "zen",
            dependencies: [
                "ControlProtocol", "AgentSetup", "ServerKit", "LayoutKit", "WorktreeKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "cli/Sources/zen",
            swiftSettings: warningsAsErrors
        ),
        .target(
            name: "TestProcessDefaults",
            path: "cli/Tests/TestProcessDefaults",
            publicHeadersPath: "."
        ),
        .target(
            name: "ZenTermTestSupport",
            dependencies: [
                "TerminalKit", "ServerKit", "TestProcessDefaults", "WorktreeKit",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Tests/ZenTermTestSupport",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "TerminalKitTests",
            dependencies: [
                "TerminalKit", "ServerKit", "ZenTermTestSupport",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Tests/TerminalKitTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "PaneKitTests",
            dependencies: ["PaneKit", "PageKit", "TerminalKit", "TestProcessDefaults", "ZenTermTestSupport"],
            path: "apps/macos/Tests/PaneKitTests",
            swiftSettings: warningsAsErrors
        ),
        .target(
            name: "ServerTestSupport",
            dependencies: ["ServerKit", "TerminalKit"],
            path: "apps/macos/Tests/ServerTestSupport",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "ServerKitTests",
            dependencies: [
                "ServerKit", "TerminalKit", "ZenTermTestSupport",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Tests/ServerKitTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "PageKitTests",
            dependencies: [
                "PageKit", "ZenTermTestSupport",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Tests/PageKitTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "TabKitTests",
            dependencies: ["TabKit", "TestProcessDefaults"],
            path: "apps/macos/Tests/TabKitTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "ControlProtocolTests",
            dependencies: ["ControlProtocol", "TestProcessDefaults", "ZenTermTestSupport"],
            path: "cli/Tests/ControlProtocolTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "AgentSetupTests",
            dependencies: ["AgentSetup", "TestProcessDefaults"],
            path: "cli/Tests/AgentSetupTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "zenTests",
            dependencies: [
                "zen", "ControlProtocol", "LayoutKit", "ServerKit", "TestProcessDefaults",
                "WorktreeKit", "ZenTermTestSupport",
            ],
            path: "cli/Tests/zenTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "DigestsTests",
            dependencies: ["Digests", "TestProcessDefaults"],
            path: "cli/Tests/DigestsTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "AppLogTests",
            dependencies: ["AppLog", "TestProcessDefaults"],
            path: "cli/Tests/AppLogTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "ZenTermAppTestSupport",
            dependencies: ["ZenTerm", "ZenTermTestSupport"],
            path: "apps/macos/Tests/ZenTermAppTestSupport",
            swiftSettings: warningsAsErrors + [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "IntegrationTests",
            dependencies: [
                "ZenTerm", "zen", "AgentSetup", "AppLog", "ControlProtocol", "LayoutKit", "PageKit",
                "ServerKit", "ServerTestSupport", "TerminalKit", "WorktreeKit", "ZenTermAppTestSupport",
                "ZenTermTestSupport",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Tests/IntegrationTests",
            swiftSettings: warningsAsErrors
        ),
        .testTarget(
            name: "ZenTermCoreTests",
            dependencies: [
                .product(name: "ZenTermCore", package: "ZenTermCore"),
                "ZenTermTestSupport",
            ],
            path: "cli/Tests/ZenTermCoreTests",
            swiftSettings: swift6
        ),
        .testTarget(
            name: "ZenTermTests",
            dependencies: [
                "ZenTerm", "TabKit", "LayoutKit", "ControlProtocol", "AgentSetup", "ServerKit",
                "WorktreeKit", "ZenTermAppTestSupport", "ZenTermTestSupport",
                .product(name: "ZenTermCore", package: "ZenTermCore"),
            ],
            path: "apps/macos/Tests/ZenTermTests",
            swiftSettings: warningsAsErrors + [.defaultIsolation(MainActor.self)]
        ),
    ]
)

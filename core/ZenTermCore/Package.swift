// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZenTermCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ZenTermCore", targets: ["ZenTermCore"])
    ],
    targets: [
        .binaryTarget(
            name: "ZenTermCoreFFI",
            path: "../../Frameworks/ZenTermCoreFFI.xcframework"
        ),
        // An xcframework links only on Apple platforms, so the static Linux zen links bin/linux-zen's musl libzenterm_core.a.
        .systemLibrary(name: "zenterm_coreFFI"),
        .target(
            name: "ZenTermCore",
            dependencies: [
                .target(name: "ZenTermCoreFFI", condition: .when(platforms: [.macOS])),
                .target(name: "zenterm_coreFFI", condition: .when(platforms: [.linux])),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error),
            ]
        ),
    ]
)

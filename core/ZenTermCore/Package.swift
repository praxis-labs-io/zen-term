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
        .target(
            name: "ZenTermCore",
            dependencies: ["ZenTermCoreFFI"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error),
            ]
        ),
    ]
)

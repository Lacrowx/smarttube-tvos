// swift-tools-version:6.0
import PackageDescription

// SwiftUI views, view models and services of SmartTube for Apple TV.
let package = Package(
    name: "SmartTubeTV",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .tvOS("26.0"),  // .v26 needs swift-tools-version 6.2
    ],
    products: [
        .library(name: "SmartTubeTV", targets: ["SmartTubeTV"])
    ],
    dependencies: [
        .package(path: "../SmartTubeCore")
    ],
    targets: [
        .target(
            name: "SmartTubeTV",
            dependencies: [.product(name: "SmartTubeCore", package: "SmartTubeCore")],
            path: "Sources/SmartTubeTV",
            resources: [
                .process("Localizable.xcstrings"),
                .copy("Resources/yt.solver.lib.min.js"),
                .copy("Resources/yt.solver.core.min.js"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                // tvOS uses AVKit only through its UIWindow category (`avDisplayManager`), which
                // references no AVKit symbol, so auto-linking drops AVKit and the call crashes
                // with "unrecognized selector". Link it explicitly.
                .linkedFramework("AVKit", .when(platforms: [.tvOS]))
            ]
        ),
        .testTarget(
            name: "SmartTubeTVTests",
            dependencies: [
                "SmartTubeTV",
                .product(name: "SmartTubeCore", package: "SmartTubeCore"),
            ],
            path: "Tests/SmartTubeTVTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)

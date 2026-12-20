// swift-tools-version:6.0
import PackageDescription

// SwiftUI views, view models and services of SmartTube for Apple TV.
let package = Package(
    name: "SmartTubeTV",
    defaultLocalization: "en",
    platforms: [
        .tvOS("26.0")  // not the app's 27.0: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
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
                .copy("Resources/yt.solver.lib.min.js"),
                .copy("Resources/yt.solver.core.min.js"),
                .copy("Resources/phone-page.html"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                // The app uses AVKit only through its UIWindow category (`avDisplayManager`), which
                // references no AVKit symbol, so auto-linking drops AVKit and the call crashes
                // with "unrecognized selector". Link it explicitly.
                .linkedFramework("AVKit")
            ]
        ),
        .testTarget(
            name: "SmartTubeTVTests",
            dependencies: [
                "SmartTubeTV",
                .product(name: "SmartTubeCore", package: "SmartTubeCore"),
            ],
            path: "Tests/SmartTubeTVTests",
            resources: [.copy("Media")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)

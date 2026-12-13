// swift-tools-version:6.0
import PackageDescription

// Foundation-only models, InnerTube/SponsorBlock services and stores for SmartTube for Apple TV.
let package = Package(
    name: "SmartTubeCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .tvOS("26.0"),  // .v26 needs swift-tools-version 6.2
    ],
    products: [
        .library(name: "SmartTubeCore", targets: ["SmartTubeCore"])
    ],
    targets: [
        .target(
            name: "SmartTubeCore",
            path: "Sources/SmartTubeCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SmartTubeCoreTests",
            dependencies: ["SmartTubeCore"],
            path: "Tests/SmartTubeCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)

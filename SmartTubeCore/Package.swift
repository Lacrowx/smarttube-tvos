// swift-tools-version:6.0
import PackageDescription

// Foundation-only models, InnerTube/SponsorBlock services and stores for SmartTube for Apple TV.
let package = Package(
    name: "SmartTubeCore",
    platforms: [
        .macOS(.v14),  // only so the unit tests run on the Mac with `swift test`
        .tvOS("26.0"),  // not the app's 27.0: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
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
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)

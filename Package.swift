// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Solen",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "CSupport", path: "Sources/CSupport"),
        .executableTarget(
            name: "Solen",
            dependencies: ["CSupport"],
            path: "Sources/Solen",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-Ounchecked"], .when(configuration: .release)),
            ]
        ),
        .testTarget(
            name: "SolenTests",
            dependencies: ["Solen"],
            path: "Tests/SolenTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

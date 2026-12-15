// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Puls",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "CSupport", path: "Sources/CSupport"),
        .executableTarget(
            name: "Puls",
            dependencies: ["CSupport"],
            path: "Sources/Puls",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-Ounchecked"], .when(configuration: .release)),
            ]
        ),
        .testTarget(
            name: "PulsTests",
            dependencies: ["Puls"],
            path: "Tests/PulsTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Puls",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "CSupport", path: "Sources/CSupport"),
        // Ableton Link (GPL v2 or later; this app is for personal use). The library is header-only
        // and lives in Vendor/, with the asio it is built on; this target is its plain C face.
        .target(
            name: "CLink",
            path: "Sources/CLink",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("../../Vendor/link/include"),
                .headerSearchPath("../../Vendor/asio/include"),
                .define("LINK_PLATFORM_MACOSX", to: "1"),
            ]
        ),
        // Steinberg's VST3 SDK (MIT), hosting side only, with a plain C face. Sources in Vendor/vst3.
        .target(
            name: "CVST3",
            path: "Sources/CVST3",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("../../Vendor/vst3"),
                .define("RELEASE", to: "1"),
                .unsafeFlags(["-fobjc-arc", "-Wno-everything"]),
            ],
            linkerSettings: [.linkedFramework("Cocoa")]
        ),
        .executableTarget(
            name: "Puls",
            dependencies: ["CSupport", "CLink", "CVST3"],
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
    ],
    cxxLanguageStandard: .cxx17
)

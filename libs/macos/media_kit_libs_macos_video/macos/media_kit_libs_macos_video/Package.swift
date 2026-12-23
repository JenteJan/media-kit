// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// One framework with everything mpv needs linked in, built by libs/macos/libmpv.
let libmpvBuild = "20261223"
let libmpvChecksum = "15f8ea761a485a94fcf488bde84275a3a5e200770c712a75dd996365ceed76f1"

let package = Package(
    name: "media_kit_libs_macos_video",
    platforms: [
        .macOS("12.0")
    ],
    products: [
        .library(name: "media-kit-libs-macos-video", targets: ["media_kit_libs_macos_video", "Mpv"]),
        .library(name: "Mpv", targets: ["Mpv"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .binaryTarget(
            name: "Mpv",
            url: "https://github.com/JenteJan/media-kit/releases/download/libmpv-macos-\(libmpvBuild)/libmpv-xcframeworks_\(libmpvBuild)_macos-universal_Mpv.zip",
            checksum: libmpvChecksum
        ),
        .target(
            name: "media_kit_libs_macos_video",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                "Mpv"
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        )
    ]
)

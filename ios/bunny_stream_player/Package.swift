// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// The Bunny Stream iOS SDK (https://github.com/BunnyWay/bunny-stream-ios, MIT) is
// vendored under Sources/BunnyStreamPlayer and Sources/BunnyStreamAPI instead of
// being added as a remote package. Its BunnyStreamAPI target generates code with
// Apple's OpenAPIGenerator *build-tool plugin*, which cannot be built by
// `flutter build ios` / `flutter run` (they pass `-sdk iphoneos|iphonesimulator`,
// which compiles the generator's host tool for iOS and fails, and Xcode also
// requires interactive plugin trust). The generated client is checked in under
// Sources/BunnyStreamAPI/Generated. See ../VENDORED.md for the pinned SDK version
// and how to re-sync.
let package = Package(
    name: "bunny_stream_player",
    defaultLocalization: "en",
    platforms: [
        // Matches the Bunny Stream iOS SDK (`.iOS(.v15)`).
        .iOS("15.0")
    ],
    products: [
        .library(name: "bunny-stream-player", targets: ["bunny_stream_player"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        // Same dependency pins as bunny-stream-ios 1.0.5 (Player + API targets only).
        .package(url: "https://github.com/apple/swift-openapi-runtime", exact: "1.12.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", exact: "1.0.2"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.0.0"),
        .package(url: "https://github.com/onevcat/Kingfisher.git", from: "8.2.0"),
        .package(url: "https://github.com/dagronf/SwiftSubtitles.git", from: "1.8.2"),
        .package(
            url: "https://github.com/googleads/swift-package-manager-google-interactive-media-ads-ios.git",
            exact: "3.32.0"
        ),
    ],
    targets: [
        .target(
            name: "bunny_stream_player",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                "BunnyStreamPlayer",
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        ),
        .target(
            name: "BunnyStreamAPI",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            path: "Sources/BunnyStreamAPI",
            exclude: ["LICENSE"]
        ),
        .target(
            name: "BunnyStreamPlayer",
            dependencies: [
                "BunnyStreamAPI",
                .product(name: "Kingfisher", package: "Kingfisher"),
                .product(name: "SwiftSubtitles", package: "SwiftSubtitles"),
                .product(
                    name: "GoogleInteractiveMediaAds",
                    package: "swift-package-manager-google-interactive-media-ads-ios"
                ),
            ],
            path: "Sources/BunnyStreamPlayer",
            exclude: ["LICENSE"],
            resources: [.process("Resources")]
        ),
    ]
)

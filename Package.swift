// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MasterDial",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MasterDial", targets: ["MasterDial"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-testing.git", exact: "6.2.4"),
    ],
    targets: [
        .target(
            name: "RealtimeState",
            publicHeadersPath: "include",
            cSettings: [.define("__STDC_WANT_LIB_EXT1__", to: "1")]
        ),
        .executableTarget(
            name: "MasterDial",
            dependencies: ["RealtimeState"],
            path: "Sources/MasterDial",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "MasterDialTests",
            dependencies: [
                "MasterDial",
                .product(name: "Testing", package: "swift-testing"),
            ],
            path: "Tests/MasterDialTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

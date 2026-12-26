// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuickAsk",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "QuickAsk", targets: ["QuickAsk"])
    ],
    targets: [
        .target(
            name: "QuickAskCore",
            path: "Sources/QuickAskCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "QuickAsk",
            dependencies: ["QuickAskCore"],
            path: "Sources/QuickAsk"
        ),
        .testTarget(
            name: "QuickAskTests",
            dependencies: ["QuickAskCore"],
            path: "Tests/QuickAskTests"
        )
    ]
)

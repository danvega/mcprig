// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Switchboard",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "SwitchboardCore",
            targets: ["SwitchboardCore"]
        ),
        .executable(
            name: "switchboard-proxy",
            targets: ["SwitchboardProxyCLI"]
        ),
    ],
    targets: [
        .target(
            name: "SwitchboardCore",
            path: "Sources/SwitchboardCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .executableTarget(
            name: "SwitchboardProxyCLI",
            dependencies: ["SwitchboardCore"],
            path: "Sources/SwitchboardProxyCLI",
            exclude: ["SwitchboardProxy.entitlements"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "SwitchboardCoreTests",
            dependencies: ["SwitchboardCore"],
            path: "Tests/SwitchboardCoreTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

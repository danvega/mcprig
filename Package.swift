// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MCPRig",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "MCPRigCore",
            targets: ["MCPRigCore"]
        ),
        .executable(
            name: "mcprig-proxy",
            targets: ["MCPRigProxyCLI"]
        ),
    ],
    targets: [
        .target(
            name: "MCPRigCore",
            path: "Sources/MCPRigCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .executableTarget(
            name: "MCPRigProxyCLI",
            dependencies: ["MCPRigCore"],
            path: "Sources/MCPRigProxyCLI",
            exclude: ["MCPRigProxy.entitlements"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "MCPRigCoreTests",
            dependencies: ["MCPRigCore"],
            path: "Tests/MCPRigCoreTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

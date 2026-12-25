// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-kit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "AppShellKit", targets: ["AppShellKit"]),
        .library(name: "FloatingPanelKit", targets: ["FloatingPanelKit"]),
        .library(name: "MacSystemKit", targets: ["MacSystemKit"]),
        .library(name: "LocalIPCKit", targets: ["LocalIPCKit"]),
        .library(name: "DesignTokens", targets: ["DesignTokens"]),
        .executable(name: "AppleKitVerify", targets: ["AppleKitVerify"])
    ],
    targets: [
        .target(
            name: "AppShellKit",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .target(
            name: "FloatingPanelKit",
            dependencies: ["AppShellKit"]
        ),
        .target(
            name: "MacSystemKit",
            linkerSettings: [.linkedFramework("ApplicationServices")]
        ),
        .target(name: "LocalIPCKit"),
        .target(name: "DesignTokens"),
        .executableTarget(
            name: "AppleKitVerify",
            dependencies: [
                "AppShellKit",
                "FloatingPanelKit",
                "MacSystemKit",
                "LocalIPCKit",
                "DesignTokens"
            ]
        )
    ]
)

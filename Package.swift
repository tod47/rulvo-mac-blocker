// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RulvoMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RulvoMac", targets: ["RulvoMac"]),
        .executable(name: "rulvo-mcp", targets: ["RulvoMCP"])
    ],
    targets: [
        .executableTarget(
            name: "RulvoMac",
            path: "Sources/RulvoMac"
        ),
        .executableTarget(
            name: "RulvoMCP",
            path: "Sources/RulvoMCP"
        ),
        .target(
            name: "RulvoMacRules",
            path: "Sources/RulvoMacRules"
        ),
        .testTarget(
            name: "RulvoMacCoreTests",
            dependencies: ["RulvoMacRules"],
            path: "Tests/RulvoMacCoreTests"
        )
    ]
)

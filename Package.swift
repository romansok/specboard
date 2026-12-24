// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Specboard",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Specboard", targets: ["Specboard"]),
        .executable(name: "specboard-mcp", targets: ["SpecboardMCP"]),
    ],
    targets: [
        .target(name: "Core", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "API", dependencies: ["Core"]),
        .target(name: "MCP", dependencies: ["Core", "API"]),
        .executableTarget(name: "SpecboardMCP", dependencies: ["Core", "MCP"]),
        .target(name: "Interface", dependencies: ["Core", "API"]),
        .executableTarget(name: "Specboard", dependencies: ["Interface"]),
        .executableTarget(name: "CoreCheck", dependencies: ["Core", "API", "MCP", "Interface"]),
    ]
)

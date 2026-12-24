// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Specboard",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "API", dependencies: ["Core"]),
        .target(name: "Interface", dependencies: ["Core", "API"]),
        .executableTarget(name: "Specboard", dependencies: ["Interface"]),
        .executableTarget(name: "CoreCheck", dependencies: ["Core", "API", "Interface"]),
    ]
)

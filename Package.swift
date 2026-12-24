// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Specboard",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Specboard", dependencies: ["Core"]),
        .executableTarget(name: "CoreCheck", dependencies: ["Core"]),
    ]
)

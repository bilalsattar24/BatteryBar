// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatteryBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "BatteryBarCore",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "BatteryBar",
            dependencies: ["BatteryBarCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

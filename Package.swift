// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "net-monitor", targets: ["NetMonitor"]),
    ],
    targets: [
        .executableTarget(
            name: "NetMonitor",
            path: "Sources/NetMonitor",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)

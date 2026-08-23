// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GrabadorLlamadas",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "GrabadorLlamadas",
            path: "Sources/GrabadorLlamadas",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)

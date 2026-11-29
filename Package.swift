// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "baobab",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "baobab", targets: ["Baobab"])
    ],
    targets: [
        .executableTarget(
            name: "Baobab",
            path: "Sources/Baobab",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BaobabTests",
            dependencies: ["Baobab"],
            path: "Tests/BaobabTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)

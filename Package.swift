// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PacketLens",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PacketLensCore", targets: ["PacketLensCore"]),
        .library(name: "PacketLensBuiltinPlugins", targets: ["PacketLensBuiltinPlugins"]),
        .executable(name: "PacketLens", targets: ["PacketLens"])
    ],
    targets: [
        .target(
            name: "PacketLensCore",
            path: "Sources/PacketLensCore"
        ),
        .target(
            name: "PacketLensBuiltinPlugins",
            dependencies: ["PacketLensCore"],
            path: "Sources/PacketLensBuiltinPlugins"
        ),
        .executableTarget(
            name: "PacketLens",
            dependencies: ["PacketLensCore", "PacketLensBuiltinPlugins"],
            path: "Sources/PacketLensApp"
        ),
        .testTarget(
            name: "PacketLensCoreTests",
            dependencies: ["PacketLensCore", "PacketLensBuiltinPlugins"],
            path: "Tests/PacketLensCoreTests"
        )
    ]
)

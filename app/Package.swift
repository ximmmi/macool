// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Macool",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MacoolCore",
            targets: ["MacoolCore"]
        ),
        .executable(
            name: "Macool",
            targets: ["Macool"]
        )
    ],
    targets: [
        .target(
            name: "MacoolCore",
            path: "Sources/MacoolCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreBluetooth")
            ]
        ),
        .executableTarget(
            name: "Macool",
            dependencies: ["MacoolCore"],
            path: "Sources/Macool"
        ),
        .testTarget(
            name: "MacoolCoreTests",
            dependencies: ["MacoolCore"],
            path: "Tests/MacoolCoreTests"
        )
    ]
)

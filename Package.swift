// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LosslessSwitcher",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LosslessSwitcher", targets: ["LosslessSwitcher"])
    ],
    targets: [
        .executableTarget(
            name: "LosslessSwitcher",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreAudio")
            ]
        )
    ]
)

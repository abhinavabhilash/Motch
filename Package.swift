// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Motch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Motch", targets: ["Motch"])
    ],
    targets: [
        .executableTarget(
            name: "Motch",
            path: "Sources/Motch",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Network")
            ]
        )
    ]
)

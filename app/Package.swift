// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Flint",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Flint", targets: ["Flint"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "1.0.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        .executableTarget(
            name: "Flint",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            resources: [
                .copy("Resources")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "FlintTests",
            dependencies: ["Flint"]
        )
    ],
    swiftLanguageModes: [.v5]
)

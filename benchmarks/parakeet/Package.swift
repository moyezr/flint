// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ParakeetBench",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        .executableTarget(name: "ParakeetBench", dependencies: ["FluidAudio"])
    ]
)

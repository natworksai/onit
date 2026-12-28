// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "OnIt",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Runs Parakeet on the Mac's own chip. Only the TTS trait, for Kokoro's voices: no prebuilt extras.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["TTS"])
    ],
    targets: [
        .executableTarget(name: "OnIt", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], path: "Sources/OnIt")
    ],
    swiftLanguageModes: [.v5]
)

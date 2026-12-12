// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Dictate",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Dictate", targets: ["Dictate"]),
    ],
    dependencies: [
        // traits: [] = speech recognition and VAD only: no TTS, diarizer or text-normalisation library.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", .upToNextMinor(from: "0.18.7"), traits: []),
    ],
    targets: [
        .target(name: "DictateCore"),
        .executableTarget(
            name: "Dictate",
            dependencies: ["DictateCore", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "DictateCoreTests", dependencies: ["DictateCore"]),
    ]
)

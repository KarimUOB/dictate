// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Dictate",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Dictate", targets: ["Dictate"]),
    ],
    targets: [
        .target(name: "DictateCore"),
        .executableTarget(
            name: "Dictate",
            dependencies: ["DictateCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "DictateCoreTests", dependencies: ["DictateCore"]),
    ]
)

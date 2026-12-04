// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "yaptype",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "yaptype", targets: ["YapType"]),
        .executable(name: "YapTypeIM", targets: ["YapTypeIM"]),
        .executable(name: "yapbench", targets: ["yapbench"]),
        .executable(name: "edittest", targets: ["edittest"]),
    ],
    dependencies: [
        // Speech recognition on the Neural Engine (Parakeet through CoreML). Pinned: the app's default
        // model (Parakeet Ultra) needs this revision or later.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "5be40c5efd544dfa8dcc6feea22c8068e5a10763")
    ],
    targets: [
        .target(
            name: "YapCore",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "yapbench",
            dependencies: ["YapCore", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "edittest",
            dependencies: ["YapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "YapTypeIM",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "YapType",
            dependencies: ["YapCore", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

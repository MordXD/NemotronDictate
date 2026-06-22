// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NemotronDictate",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/soniqo/speech-swift", branch: "main"),
    ],
    targets: [
        .executableTarget(
            name: "NemotronDictate",
            dependencies: [
                .product(name: "NemotronStreamingASR", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
            ],
            path: "Sources/NemotronDictate",
            resources: [
                .copy("../../Resources/NemotronDictate.entitlements"),
                .copy("../../Resources/Info.plist"),
            ]
        ),
        .executableTarget(
            name: "NemotronDictateBenchmark",
            dependencies: [
                .product(name: "NemotronStreamingASR", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
            ],
            path: "Sources/NemotronDictateBenchmark"
        ),
        .executableTarget(
            name: "NemotronDictateCLI",
            dependencies: [
                .product(name: "NemotronStreamingASR", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
            ],
            path: "Sources/NemotronDictateCLI"
        ),
    ]
)

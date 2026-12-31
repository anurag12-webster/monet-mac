// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Monet",
    platforms: [.macOS("14.0")],
    dependencies: [
        // MLX itself: Nemotron 3 Diarization is implemented in this target.
        .package(url: "https://github.com/ml-explore/mlx-swift.git", .upToNextMajor(from: "0.30.6")),
        // Parakeet ASR, audio loading and Hugging Face downloads with progress.
        .package(url: "https://github.com/Blaizzy/mlx-audio-swift.git", branch: "main"),
        .package(url: "https://github.com/huggingface/swift-huggingface.git", .upToNextMajor(from: "0.8.1")),
        // S1-mini, the on-device Clean Up model.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", .upToNextMajor(from: "3.31.3")),
        .package(url: "https://github.com/huggingface/swift-transformers.git", .upToNextMajor(from: "1.3.0"))
    ],
    targets: [
        .binaryTarget(
            name: "Moonshine",
            url: "https://github.com/moonshine-ai/moonshine-swift/releases/download/v0.0.69/Moonshine.xcframework.zip",
            checksum: "953f852898461d5d0bc18765ca48aa35944f41882b91b3921980c19481319743"
        ),
        // Built by scripts/build-tinyasr.sh.
        .binaryTarget(name: "TinyASR", path: "Vendor/TinyASR.xcframework"),
        .target(
            name: "MoonshineVoice",
            dependencies: ["Moonshine"],
            path: "Vendor/MoonshineVoice",
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .executableTarget(
            name: "Monet",
            dependencies: [
                "MoonshineVoice",
                "TinyASR",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXAudioCore", package: "mlx-audio-swift"),
                .product(name: "MLXAudioSTT", package: "mlx-audio-swift"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ],
            path: "Sources/Monet",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                // macOS 26 only; the app still launches on 14.
                .unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "Speech"]),
                .unsafeFlags([
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks"
                ])
            ]
        ),
        .testTarget(name: "MonetTests", dependencies: ["Monet"], path: "Tests/MonetTests")
    ]
)

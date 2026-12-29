// swift-tools-version: 5.10
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import PackageDescription

// Moteur OCR IA (GLM-OCR) sur MLX. Paquet à part : MLX est lourd à compiler et n'est pas
// nécessaire aux tests de KyokashoKit. MLX récent rétroporté sur iOS 16 : forks NOxygen59/mlx-swift et
// NOxygen59/mlx-swift-lm, branche ipad-ios16 (voir leur IPAD-IOS16.md). GLM-OCR et Qwen3.5 y sont en amont.
let package = Package(
    name: "GLMOCRKit",
    platforms: [.iOS(.v16), .macOS(.v14)],
    products: [.library(name: "GLMOCRKit", targets: ["GLMOCRKit"])],
    dependencies: [
        .package(path: "../KyokashoKit"),
        .package(url: "https://github.com/NOxygen59/mlx-swift-lm", branch: "ipad-ios16"),
        // MLX et MLXNN employés directement par PaddleOCR-VL (PADDLE-APP-001) : même fork et même épingle que
        // mlx-swift-lm, accord de NOxygen59 du 16/12/2026.
        .package(url: "https://github.com/NOxygen59/mlx-swift", branch: "ipad-ios16"),
        // Tokenizers (iOS 16) : mlx-swift-lm 3.x ne charge plus les tokenizers lui-même.
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.3.5"),
    ],
    targets: [
        .target(name: "GLMOCRKit", dependencies: [
            .product(name: "OCRKit", package: "KyokashoKit"),
            .product(name: "ONNXOCRKit", package: "KyokashoKit"),
            .product(name: "MLXVLM", package: "mlx-swift-lm"),
            // Même paquet, même épingle : architecture de Hy-MT3 (traduction, texte seul).
            .product(name: "MLXLLM", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
            .product(name: "Tokenizers", package: "swift-transformers"),
        ]),
        .testTarget(name: "GLMOCRKitTests", dependencies: ["GLMOCRKit"]),
    ]
)

// swift-tools-version: 5.10
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import PackageDescription

let package = Package(
    name: "KyokashoKit",
    defaultLocalization: "fr",
    platforms: [.iOS(.v16), .macOS(.v14)],
    products: [
        .library(name: "ReaderCore", targets: ["ReaderCore"]),
        .library(name: "DiagnosticKit", targets: ["DiagnosticKit"]),
        .library(name: "OCRKit", targets: ["OCRKit"]),
        .library(name: "DictionaryKit", targets: ["DictionaryKit"]),
        .library(name: "ReviewKit", targets: ["ReviewKit"]),
        .library(name: "ONNXOCRKit", targets: ["ONNXOCRKit"]),
        .library(name: "MorphologyKit", targets: ["MorphologyKit"]),
        .library(name: "GrammarKit", targets: ["GrammarKit"]),
        .library(name: "StudyKit", targets: ["StudyKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.11.1"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.20"),
        // Miroir NOxygen59 (24/11/2026) : le dépôt de Microsoft et download.onnxruntime.ai sont hors ligne. Branche
        // `kyokasho` = tag 1.24.2 de Microsoft, binaires originaux (mêmes empreintes) servis par la release du miroir.
        .package(url: "https://github.com/NOxygen59/onnxruntime-swift-package-manager", revision: "bfb3fbbe50a563dbc3bcb8984596905f6352d03f"),
        // Branche main fixée : le tag 5.0.0 garde l API en interne.
        .package(url: "https://github.com/open-spaced-repetition/swift-fsrs", revision: "4fbaf20184d62f82a9f44f343337c61a2c5483e9"),
    ],
    targets: [
        // Code original (MIT) : événements typés du journal, sans dépendance (PLAN-DIAG-001, E1). Les paquets qui
        // émettent en dépendent directement ; l'app branche le récepteur.
        .target(name: "DiagnosticKit"),
        // Code original (MIT) : modèles, base, import, réglages, logique pure.
        .target(
            name: "ReaderCore",
            // ZIPFoundation : déjà utilisé par DictionaryKit (même version résolue) ; sert au paquet .kyokasho.
            dependencies: ["DiagnosticKit",
                           .product(name: "GRDB", package: "GRDB.swift"),
                           .product(name: "ZIPFoundation", package: "ZIPFoundation")]
        ),
        // Code original (MIT) : moteurs OCR, boîtes de caractères, cache, banc d'essai.
        .target(name: "OCRKit", dependencies: ["ReaderCore", "DiagnosticKit"]),
        // Code porté de Yomitan (GPL-3.0-or-later) : déconjugaison, fonctions japonaises.
        .target(name: "YomitanKit", resources: [.copy("Resources/japanese-transforms.json")]),
        // Code original (MIT) : base de dictionnaires, import Yomitan, recherche, rendu HTML.
        .target(name: "DictionaryKit", dependencies: [
            "YomitanKit",
            "DiagnosticKit", // PLAN-DIAG-001 E3 tranche 5 (AV-DIAG-006 AV6-02) : replis des dictionnaires
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
        ]),
        // Code original (MIT) : moteurs OCR ONNX (PP-OCRv5, NDLOCR-Lite), modèles téléchargés à part.
        .target(name: "ONNXOCRKit", dependencies: [
            "OCRKit",
            .product(name: "onnxruntime", package: "onnxruntime-swift-package-manager"),
        ]),
        // Code original (MIT) : cartes, modèles, révisions FSRS, médias.
        .target(name: "ReviewKit", dependencies: [
            "DiagnosticKit", // PLAN-DIAG-001 E3 tranche 4 (AV-DIAG-005 AV5-02) : replis des cartes
            .product(name: "FSRS", package: "swift-fsrs"),
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
        ]),
        // MeCab 0.996 (Taku Kudo, licence BSD choisie parmi GPL / LGPL / BSD) : analyseur morphologique.
        .target(
            name: "MeCabC",
            exclude: ["LICENSE-BSD"],
            cxxSettings: [.define("HAVE_CONFIG_H"), .unsafeFlags(["-w"])]
        ),
        // Code original (MIT) : découpage en mots et lectures (MeCab + dictionnaire UniDic téléchargé à part).
        .target(name: "MorphologyKit", dependencies: ["MeCabC"]),
        // Fiches de grammaire (contenu original) et repérage dans un texte découpé par MeCab.
        .target(name: "GrammarKit", dependencies: ["MorphologyKit"], resources: [.process("Resources")]),
        // Manuels analysés → leçons, phrases vérifiées et questions d'examen, rangés dans un kit lisible sans l'app.
        .target(name: "StudyKit", dependencies: ["GrammarKit", "MorphologyKit", .product(name: "GRDB", package: "GRDB.swift"), .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .testTarget(name: "ReaderCoreTests", dependencies: ["ReaderCore", "DiagnosticKit", "OCRKit", "ReviewKit"]),
        .testTarget(name: "DiagnosticKitTests", dependencies: ["DiagnosticKit"]),
        // Compile le vrai orchestrateur App via un lien, avec des adaptateurs Mac sans interface.
        .testTarget(name: "PageShiftTests", dependencies: ["ReaderCore", "OCRKit", "ReviewKit", "DiagnosticKit"]),
        .testTarget(name: "YomitanKitTests", dependencies: ["YomitanKit"]),
        .testTarget(name: "DictionaryKitTests", dependencies: ["DictionaryKit", "DiagnosticKit"]),
        .testTarget(name: "OCRKitTests", dependencies: ["OCRKit", "DiagnosticKit"]),
        .testTarget(name: "ReviewKitTests", dependencies: ["ReviewKit", "DiagnosticKit", "DictionaryKit", "MorphologyKit", "ReaderCore"]),
        .testTarget(name: "ONNXOCRKitTests", dependencies: ["ONNXOCRKit"]),
        .testTarget(name: "MorphologyKitTests", dependencies: ["MorphologyKit"]),
        .testTarget(name: "GrammarKitTests", dependencies: ["GrammarKit", "MorphologyKit", "OCRKit"]),
        .testTarget(name: "StudyKitTests", dependencies: ["StudyKit", "GrammarKit", "MorphologyKit", "DictionaryKit", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "BackupIntegrationTests", dependencies: ["ReaderCore", "ReviewKit", "DictionaryKit"]),
    ],
    cxxLanguageStandard: .cxx14
)

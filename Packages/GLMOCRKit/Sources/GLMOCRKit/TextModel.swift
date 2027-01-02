// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN
import OCRKit

/// Chargement des modèles dont l'app ne se sert qu'avec du texte : chat (Qwen3.5 et sa famille, Gemma 4) et traduction (Hy-MT3). Mesures du 01/01/2027 sur
/// Mac M2 Pro en Metal 3.0, Qwen3.5 4B : pic de 4,1 à 3,6 Go, question de 1 900 jetons lue en 3,5 s au lieu de 4,8 s.
enum TextModel {
    /// Un dossier de modèle porte l'identifiant du modèle.
    static func reads(_ directory: URL) -> Bool {
        let id = directory.lastPathComponent
        return id == ModelSpec.hymt3.id || ModelSpec.isQwen35Family(id)
    }

    static func load(_ configuration: ModelConfiguration) async throws -> ModelContainer {
        // Sans la partie image du modèle (0,7 Go chez Qwen3.5), que personne n'appelle.
        let gemma = configuration.name.split(separator: "/").last.map(String.init) == ModelSpec.gemma4e4bheretic.id
        let container = gemma ? try await withError { try await GemmaModel.load(configuration) }
            : try await LLMModelFactory.shared.loadContainer(from: LocalOnly(), using: TransformersTokenizerLoader(), configuration: configuration)
        try await withError { try await container.perform { context in
            // Le `bfloat16` est imité sous iOS 16 ; le `float16` est natif, et plus proche du calcul en 32 bits.
            context.model.update(parameters: context.model.mapParameters { $0.dtype == .bfloat16 ? $0.asType(.float16) : $0 })
            eval(context.model.parameters())
            try Task.checkCancellation()
            // Metal compile ses noyaux au premier calcul (5 à 25 s sur Mac après une installation) : autant que ce soit ici.
            let warmUp = try await context.processor.prepare(input: UserInput(chat: [.user("はい")]))
            _ = try MLXLMCommon.generate(input: warmUp, parameters: GenerateParameters(maxTokens: 2, temperature: 0), context: context) { (_: [Int]) in .more }
        } }
        return container
    }
}

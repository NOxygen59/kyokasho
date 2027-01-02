// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN
import OCRKit

/// Gemma 4 E4B : le chargement de MLXLLM garderait en mémoire sa table « par couche » (1,6 Go). Ici, elle reste dans le fichier du modèle.
/// Mesures du 01/01/2027 sur Mac M2 Pro : 2,6 Go de poids au lieu de 4,2, pic de l'app de 3,9 Go au lieu de 5,5, mêmes textes.
enum GemmaModel {
    private static let table = "language_model.model.embed_tokens_per_layer"

    static func load(_ configuration: ModelConfiguration) async throws -> ModelContainer {
        guard case .directory(let directory) = configuration.id else { throw CocoaError(.fileNoSuchFile) }
        let file = directory.appendingPathComponent("model.safetensors")
        let model = try await LLMTypeRegistry.shared.createModel(configuration: Data(contentsOf: directory.appendingPathComponent("config.json")), modelType: "gemma4")
        let stored = try PerLayerTable(file: file)
        // Rien n'est lu avant `eval` (`TextModel.load`) : les poids écartés ici (table, image, son) ne le seront jamais.
        var weights = try loadArrays(url: file).filter { !$0.key.contains("embed_tokens_per_layer") }
        weights = model.sanitize(weights: weights)
        try model.update(modules: .unflattened([(table, stored)]), verify: .none)
        quantize(model: model) { path, _ in weights["\(path).scales"] == nil ? nil : (64, 4, .affine) }
        weights["\(table).weight"] = stored.weight
        try model.update(parameters: .unflattened(weights), verify: [.all])
        let tokenizer = try await TransformersTokenizerLoader().load(from: directory)
        var ready = configuration
        // Fin de texte et fin de tour : `generation_config.json` du modèle.
        ready.eosTokenIds = [1, 106, 50]
        return ModelContainer(context: ModelContext(configuration: ready, model: model, processor: Processor(tokenizer: tokenizer), tokenizer: tokenizer))
    }

    private struct Processor: UserInputProcessor {
        let tokenizer: any MLXLMCommon.Tokenizer
        func prepare(input: UserInput) throws -> LMInput {
            let messages = DefaultMessageGenerator().generate(from: input)
            return LMInput(tokens: MLXArray(try tokenizer.applyChatTemplate(messages: messages, tools: input.tools, additionalContext: input.additionalContext)))
        }
    }
}

/// Table « par couche » de Gemma 4, lue mot par mot dans le fichier du modèle : 6 Ko par mot.
final class PerLayerTable: Embedding {
    private struct Part { let start: UInt64, row: Int, type: DType }
    private let handle: FileHandle, parts: [Part], words: Int

    init(file: URL) throws {
        handle = try FileHandle(forReadingFrom: file)
        let end = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        let size = (try handle.read(upToCount: 8) ?? Data()).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard size > 0, size < 50_000_000, size + 8 < end,
              let header = try JSONSerialization.jsonObject(with: handle.read(upToCount: Int(size)) ?? Data()) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        var words: Set<Int> = []
        parts = try [("weight", ["U32": (DType.uint32, 4)]), ("scales", ["BF16": (.bfloat16, 2), "F16": (.float16, 2)]), ("biases", ["BF16": (.bfloat16, 2), "F16": (.float16, 2)])].map { name, types in
            guard let entry = header.first(where: { $0.key.hasSuffix("embed_tokens_per_layer." + name) })?.value as? [String: Any],
                  let shape = entry["shape"] as? [Int], shape.count == 2, shape.allSatisfy({ $0 > 0 }), let at = entry["data_offsets"] as? [Int], at.count == 2, at[0] >= 0,
                  let type = (entry["dtype"] as? String).flatMap({ types[$0] }), at[1] - at[0] == shape[0] * shape[1] * type.1, 8 + size + UInt64(at[1]) <= end else { throw CocoaError(.fileReadCorruptFile) }
            words.insert(shape[0])
            return Part(start: 8 + size + UInt64(at[0]), row: shape[1] * type.1, type: type.0)
        }
        guard words.count == 1, parts[0].row == parts[1].row * 16, parts[1].row == parts[2].row else { throw CocoaError(.fileReadCorruptFile) }
        self.words = words.first!
        super.init(weight: MLXArray.zeros([1], dtype: .float16))
    }

    deinit { try? handle.close() }

    override func callAsFunction(_ x: MLXArray) -> MLXArray {
        let ids = x.asArray(Int32.self)
        let read = parts.map { part in
            var bytes = Data(count: ids.count * part.row)
            bytes.withUnsafeMutableBytes { buffer in
                for (place, id) in ids.enumerated() where id >= 0 && Int(id) < words {
                    // Une lecture ratée laisse des zéros ; le fichier, déjà ouvert, reste lisible même effacé.
                    _ = pread(handle.fileDescriptor, buffer.baseAddress! + place * part.row, part.row, off_t(part.start) + off_t(id) * off_t(part.row))
                }
            }
            return MLXArray(bytes, x.shape + [part.row / part.type.size], dtype: part.type)
        }
        return dequantized(read[0], scales: read[1].asType(.float16), biases: read[2].asType(.float16), groupSize: 64, bits: 4, mode: .affine)
    }
}

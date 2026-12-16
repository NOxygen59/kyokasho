// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59
//
// Portage de PaddleOCR-VL depuis mlx-vlm (MIT, Copyright © 2025 Prince Canuma), `mlx_vlm/models/paddleocr_vl`,
// avec la structure Swift de `GlmOcr` de mlx-swift-lm (MIT, Copyright © ml-explore).

import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXNN
import MLXVLM

/// PaddleOCR-VL 1.8 (PaddlePaddle, Apache 2.0) : lit **une zone** d'image, texte, furigana ou tableau.
///
/// PADDLE-APP-001 : modèle porté et comparé étage par étage aux témoins Python, **pas encore branché** à la lecture de
/// l'app. `register()` le fait connaître au chargeur commun sans modifier les forks MLX.
enum PaddleOCRVL {
    enum Failure: Error, Equatable {
        /// Réglages du modèle différents de ceux portés ici : on refuse plutôt que de lire de travers.
        case unsupportedConfiguration
        /// Consigne autre que les deux du modèle.
        case instruction
        /// Il faut exactement une image, lisible.
        case image
        /// Les repères d'image du texte ne correspondent pas à l'image.
        case imageTokens
        /// Chaque zone part d'un cache neuf et complet : ni reste d'une lecture précédente, ni couche manquante.
        case warmCache
    }

    /// Consignes du modèle, à employer telles quelles.
    enum Instruction: String { case text = "OCR:", table = "Table Recognition:" }

    /// À appeler avant de charger le modèle ; rappeler ne change rien.
    static func register() async {
        await VLMTypeRegistry.shared.registerModelType("paddleocr_vl") { data in
            try PaddleOCRVLModel(JSONDecoder().decode(Configuration.self, from: data))
        }
        await VLMProcessorTypeRegistry.shared.registerProcessorType("PaddleOCRVLProcessor") { data, tokenizer in
            try Processor(JSONDecoder().decode(ProcessorConfiguration.self, from: data), tokenizer: tokenizer)
        }
    }

    // MARK: - Réglages

    struct Configuration: Decodable, Sendable {
        struct Vision: Decodable, Sendable {
            let hiddenSize: Int, layers: Int, heads: Int, intermediateSize: Int
            let patchSize: Int, imageSize: Int, mergeSize: Int, normEps: Float
            enum CodingKeys: String, CodingKey {
                case hiddenSize = "hidden_size", layers = "num_hidden_layers", heads = "num_attention_heads"
                case intermediateSize = "intermediate_size", patchSize = "patch_size", imageSize = "image_size"
                case mergeSize = "spatial_merge_size", normEps = "layer_norm_eps"
            }
        }
        struct Rope: Decodable, Sendable {
            let sections: [Int]
            enum CodingKeys: String, CodingKey { case sections = "mrope_section" }
        }
        let hiddenSize: Int, layers: Int, heads: Int, kvHeads: Int, headDim: Int, intermediateSize: Int, vocabularySize: Int
        let normEps: Float, ropeTheta: Float, rope: Rope, imageToken: Int, useBias: Bool, tied: Bool
        let vision: Vision

        /// Seul le profil de PaddleOCR-VL 1.8 a été comparé à la référence : tout autre est refusé avant de construire.
        var isSupported: Bool {
            let v = vision
            return [hiddenSize, layers, heads, kvHeads, headDim, intermediateSize, vocabularySize, imageToken] == [1024, 18, 16, 2, 128, 3072, 103_424, 100_295]
                && normEps == 1e-5 && ropeTheta == 500_000 && rope.sections == [16, 24, 24] && !useBias && !tied
                && [v.hiddenSize, v.layers, v.heads, v.intermediateSize, v.patchSize, v.imageSize, v.mergeSize]
                == [1152, 27, 16, 4304, PaddleImage.patch, 384, PaddleImage.merge] && v.normEps == 1e-6
        }

        enum CodingKeys: String, CodingKey {
            case hiddenSize = "hidden_size", layers = "num_hidden_layers", heads = "num_attention_heads"
            case kvHeads = "num_key_value_heads", headDim = "head_dim", intermediateSize = "intermediate_size"
            case vocabularySize = "vocab_size", normEps = "rms_norm_eps", ropeTheta = "rope_theta", rope = "rope_scaling"
            case imageToken = "image_token_id", useBias = "use_bias", tied = "tie_word_embeddings", vision = "vision_config"
        }
    }

    struct ProcessorConfiguration: Decodable, Sendable {
        let mean: [Double], std: [Double], minPixels: Int, maxPixels: Int, mergeSize: Int, patchSize: Int, temporalPatchSize: Int
        enum CodingKeys: String, CodingKey {
            case mean = "image_mean", std = "image_std", minPixels = "min_pixels", maxPixels = "max_pixels"
            case mergeSize = "merge_size", patchSize = "patch_size", temporalPatchSize = "temporal_patch_size"
        }
        /// `PaddleImage` a ces réglages en dur : tout autre réglage est refusé.
        var isSupported: Bool {
            mean == [0.5, 0.5, 0.5] && std == mean && minPixels == PaddleImage.minPixels && maxPixels == PaddleImage.maxPixels
                && mergeSize == PaddleImage.merge && patchSize == PaddleImage.patch && temporalPatchSize == 1
        }
    }

    // MARK: - Entrée

    struct Processor: UserInputProcessor {
        static let imageToken = "<|IMAGE_PLACEHOLDER|>"
        private let tokenizer: any MLXLMCommon.Tokenizer

        init(_ configuration: ProcessorConfiguration, tokenizer: any MLXLMCommon.Tokenizer) throws {
            guard configuration.isSupported else { throw Failure.unsupportedConfiguration }
            self.tokenizer = tokenizer
        }

        func prepare(input: UserInput) async throws -> LMInput {
            guard input.images.count == 1, input.videos.isEmpty, let image = input.images.first else { throw Failure.image }
            let text: String
            switch input.prompt {
            case .text(let prompt): text = prompt
            case .chat(let messages): text = messages.last?.content ?? ""
            case .messages: throw Failure.unsupportedConfiguration
            }
            guard let instruction = Instruction(rawValue: text) else { throw Failure.instruction }
            let ci = try image.asCIImage()
            try PaddleImage.checkSource(width: ci.extent.width, height: ci.extent.height)
            guard let cg = ci.cgImage ?? CIContext().createCGImage(ci, from: ci.extent) else { throw Failure.image }
            return try prepare(PaddleImage.rgb(cg), instruction: instruction)
        }

        func prepare(_ image: PaddleImage.RGB, instruction: Instruction) throws -> LMInput {
            let patches = try PaddleImage.patches(image)
            let pixels = MLXArray(patches.values, [patches.gridHeight * patches.gridWidth, 3, PaddleImage.patch, PaddleImage.patch])
            let tokens = try tokens(instruction: instruction, gridHeight: patches.gridHeight, gridWidth: patches.gridWidth)
            return LMInput(text: .init(tokens: MLXArray(tokens.map { Int32($0) })[.newAxis, 0...]),
                           image: .init(pixels: pixels, frames: [THW(1, patches.gridHeight, patches.gridWidth)]))
        }

        /// Gabarit du modèle, avec un repère par bloc de 2 × 2 carreaux.
        func tokens(instruction: Instruction, gridHeight: Int, gridWidth: Int) throws -> [Int] {
            let text = "<|begin_of_sentence|>User: <|IMAGE_START|>\(Self.imageToken)<|IMAGE_END|>\(instruction.rawValue)\nAssistant:\n"
            let encoded = tokenizer.encode(text: text, addSpecialTokens: false)
            guard let id = tokenizer.convertTokenToId(Self.imageToken), encoded.filter({ $0 == id }).count == 1,
                  let at = encoded.firstIndex(of: id) else { throw Failure.imageTokens }
            let count = gridHeight * gridWidth / (PaddleImage.merge * PaddleImage.merge)
            return encoded[..<at] + Array(repeating: id, count: count) + encoded[(at + 1)...]
        }
    }

    // MARK: - Positions

    /// Positions à trois axes (temps, hauteur, largeur) : le texte avance d'un pas sur les trois, l'image s'étale en
    /// hauteur et en largeur depuis la fin du texte qui la précède, puis le texte reprend après le plus grand des deux.
    /// - Returns: les trois axes, puis l'écart à ajouter au rang d'un jeton écrit ensuite.
    static func positions(tokens: [Int], imageToken: Int, gridHeight: Int, gridWidth: Int) throws -> (axes: [[Int32]], delta: Int) {
        let h = gridHeight / PaddleImage.merge, w = gridWidth / PaddleImage.merge
        guard let start = tokens.firstIndex(of: imageToken), h > 0, w > 0, start + h * w <= tokens.count,
              tokens[start ..< start + h * w].allSatisfy({ $0 == imageToken }),
              !tokens[(start + h * w)...].contains(imageToken) else { throw Failure.imageTokens }
        let before = (0 ..< start).map { Int32($0) }
        let next = start + max(h, w), after = (0 ..< tokens.count - start - h * w).map { Int32(next + $0) }
        let time = [Int32](repeating: Int32(start), count: h * w)
        let height = (0 ..< h * w).map { Int32(start + $0 / w) }, width = (0 ..< h * w).map { Int32(start + $0 % w) }
        return ([before + time + after, before + height + after, before + width + after], next + after.count - tokens.count)
    }

    /// Lignes d'une table apprise. Nos forks MLX (bfloat logiciel, iOS 16) décompressent en 16 bits avec 1,2 % de perte, contre
    /// 0,09 % en Python : on décompresse en 32 bits, puis on arrondit une seule fois.
    fileprivate static func rows(_ table: Embedding, _ ids: MLXArray) -> MLXArray {
        guard let packed = table as? QuantizedEmbedding else { return table(ids) }
        return dequantized(packed.weight[ids], scales: packed.scales[ids].asType(.float32), biases: packed.biases.map { $0[ids].asType(.float32) },
                           groupSize: packed.groupSize, bits: packed.bits).asType(packed.scales.dtype)
    }

    /// Rotation par moitiés : `(a, b)` donne `(-b, a)`.
    fileprivate static func rotateHalf(_ x: MLXArray) -> MLXArray {
        let half = x.dim(-1) / 2
        return concatenated([-x[.ellipsis, half...], x[.ellipsis, ..<half]], axis: -1)
    }

    fileprivate static func inverseFrequencies(_ dim: Int, base: Float) -> MLXArray {
        1 / pow(MLXArray(base), MLXArray(stride(from: 0, to: dim, by: 2).map { Float($0) }) / Float(dim))
    }

    // MARK: - Vue

    fileprivate final class VisionAttention: Module {
        let heads: Int
        @ModuleInfo var qkv: Linear
        @ModuleInfo(key: "out_proj") var out: Linear

        init(_ c: Configuration.Vision) {
            heads = c.heads
            _qkv.wrappedValue = Linear(c.hiddenSize, c.hiddenSize * 3)
            _out.wrappedValue = Linear(c.hiddenSize, c.hiddenSize)
        }

        func callAsFunction(_ x: MLXArray, cos: MLXArray, sin: MLXArray) -> MLXArray {
            let n = x.dim(1)
            let parts = qkv(x).reshaped(1, n, 3, heads, -1).transposed(2, 0, 3, 1, 4)
            func turned(_ y: MLXArray) -> MLXArray { (y * cos + rotateHalf(y) * sin).asType(y.dtype) }
            let q = turned(parts[0]), k = turned(parts[1])
            let y = MLXFast.scaledDotProductAttention(queries: q, keys: k, values: parts[2], scale: pow(Float(q.dim(-1)), -0.5), mask: .none)
            return out(y.transposed(0, 2, 1, 3).reshaped(1, n, -1))
        }
    }

    fileprivate final class VisionMLP: Module {
        @ModuleInfo var fc1: Linear
        @ModuleInfo var fc2: Linear
        init(_ c: Configuration.Vision) {
            _fc1.wrappedValue = Linear(c.hiddenSize, c.intermediateSize)
            _fc2.wrappedValue = Linear(c.intermediateSize, c.hiddenSize)
        }
        func callAsFunction(_ x: MLXArray) -> MLXArray { fc2(geluApproximate(fc1(x))) }
    }

    fileprivate final class VisionLayer: Module {
        @ModuleInfo(key: "layer_norm1") var norm1: LayerNorm
        @ModuleInfo(key: "self_attn") var attention: VisionAttention
        @ModuleInfo(key: "layer_norm2") var norm2: LayerNorm
        @ModuleInfo var mlp: VisionMLP
        init(_ c: Configuration.Vision) {
            _norm1.wrappedValue = LayerNorm(dimensions: c.hiddenSize, eps: 1e-6)
            _attention.wrappedValue = VisionAttention(c)
            _norm2.wrappedValue = LayerNorm(dimensions: c.hiddenSize, eps: 1e-6)
            _mlp.wrappedValue = VisionMLP(c)
        }
        func callAsFunction(_ x: MLXArray, cos: MLXArray, sin: MLXArray) -> MLXArray {
            let h = x + attention(norm1(x), cos: cos, sin: sin)
            return h + mlp(norm2(h))
        }
    }

    fileprivate final class VisionEmbeddings: Module {
        let side: Int
        @ModuleInfo(key: "patch_embedding") var patch: Conv2d
        @ModuleInfo(key: "position_embedding") var position: Embedding

        init(_ c: Configuration.Vision) {
            side = c.imageSize / c.patchSize
            _patch.wrappedValue = Conv2d(inputChannels: 3, outputChannels: c.hiddenSize, kernelSize: .init(c.patchSize), stride: .init(c.patchSize))
            _position.wrappedValue = Embedding(embeddingCount: side * side, dimensions: c.hiddenSize)
        }

        /// Position de chaque carreau sur la grille apprise : indices voisins et part du second.
        private func axis(_ count: Int) -> (low: [Int32], high: [Int32], part: MLXArray) {
            let at = (0 ..< count).map { count == 1 ? 0 : (Float($0) + 0.5) * Float(side) / Float(count) - 0.5 }
            let low = at.map { min(max(Int32($0.rounded(.down)), 0), Int32(side - 1)) }
            let high = at.map { min(max(Int32($0.rounded(.down)) + 1, 0), Int32(side - 1)) }
            return (low, high, MLXArray(zip(at, low).map { $0 - Float($1) }))
        }

        func callAsFunction(_ pixels: MLXArray, gridHeight: Int, gridWidth: Int) -> MLXArray {
            let patches = patch(pixels.asType(patch.weight.dtype).transposed(0, 2, 3, 1)).reshaped(1, gridHeight * gridWidth, -1)
            let learned = rows(position, MLXArray(0 ..< Int32(side * side))).reshaped(side, side, -1)
            let rows = axis(gridHeight), columns = axis(gridWidth)
            let y = rows.part.reshaped(-1, 1, 1), x = columns.part.reshaped(1, -1, 1)
            func pick(_ r: [Int32], _ c: [Int32]) -> MLXArray { learned[MLXArray(r)][0..., MLXArray(c)] }
            let blended = (1 - y) * (1 - x) * pick(rows.low, columns.low) + (1 - y) * x * pick(rows.low, columns.high)
                + y * (1 - x) * pick(rows.high, columns.low) + y * x * pick(rows.high, columns.high)
            return patches + blended.asType(learned.dtype).reshaped(1, gridHeight * gridWidth, -1)
        }
    }

    /// Réunit 2 × 2 carreaux voisins et les traduit dans la langue du modèle de texte.
    fileprivate final class Projector: Module {
        let merge: Int
        @ModuleInfo(key: "pre_norm") var norm: LayerNorm
        @ModuleInfo(key: "linear_1") var linear1: Linear
        @ModuleInfo(key: "linear_2") var linear2: Linear
        init(_ c: Configuration.Vision, output: Int) {
            merge = c.mergeSize
            let wide = c.hiddenSize * merge * merge
            _norm.wrappedValue = LayerNorm(dimensions: c.hiddenSize, eps: 1e-6)
            _linear1.wrappedValue = Linear(wide, wide)
            _linear2.wrappedValue = Linear(wide, output)
        }
        func callAsFunction(_ x: MLXArray, gridHeight: Int, gridWidth: Int) -> MLXArray {
            let h = gridHeight / merge, w = gridWidth / merge
            let blocks = norm(x).reshaped(h, merge, w, merge, -1).transposed(0, 2, 1, 3, 4).reshaped(h * w, -1)
            return linear2(gelu(linear1(blocks)))   // GELU exacte ici, approchée dans les couches : voulu par le modèle.
        }
    }

    final class VisionModel: Module {
        /// Le tiret bas la tient hors des poids attendus par MLXNN.
        private let _angles: MLXArray
        @ModuleInfo fileprivate var embeddings: VisionEmbeddings
        fileprivate let layers: [VisionLayer]
        @ModuleInfo(key: "post_layernorm") fileprivate var norm: LayerNorm
        @ModuleInfo fileprivate var projector: Projector

        init(_ c: Configuration.Vision, output: Int) {
            _angles = inverseFrequencies(c.hiddenSize / c.heads / 2, base: 10_000)
            layers = (0 ..< c.layers).map { _ in VisionLayer(c) }
            super.init()
            _embeddings.wrappedValue = VisionEmbeddings(c)
            _norm.wrappedValue = LayerNorm(dimensions: c.hiddenSize, eps: c.normEps)
            _projector.wrappedValue = Projector(c, output: output)
        }

        /// `observe` : tests seulement, reçoit la sortie de chaque étage (départ : -1).
        func callAsFunction(_ pixels: MLXArray, gridHeight: Int, gridWidth: Int, observe: ((Int, MLXArray) -> Void)? = nil) -> MLXArray {
            var h = embeddings(pixels, gridHeight: gridHeight, gridWidth: gridWidth)
            observe?(-1, h)
            let rows = MLXArray((0 ..< gridHeight * gridWidth).map { Float($0 / gridWidth) }).reshaped(-1, 1) * _angles
            let columns = MLXArray((0 ..< gridHeight * gridWidth).map { Float($0 % gridWidth) }).reshaped(-1, 1) * _angles
            let turn = concatenated([rows, columns, rows, columns], axis: -1)
            let cos = MLX.cos(turn), sin = MLX.sin(turn)
            for (i, layer) in layers.enumerated() {
                h = layer(h, cos: cos, sin: sin)
                observe?(i, h)
            }
            return projector(norm(h), gridHeight: gridHeight, gridWidth: gridWidth)
        }
    }

    // MARK: - Texte

    fileprivate final class TextAttention: Module {
        let heads: Int, kvHeads: Int, headDim: Int
        @ModuleInfo(key: "q_proj") var q: Linear
        @ModuleInfo(key: "k_proj") var k: Linear
        @ModuleInfo(key: "v_proj") var v: Linear
        @ModuleInfo(key: "o_proj") var o: Linear
        init(_ c: Configuration) {
            (heads, kvHeads, headDim) = (c.heads, c.kvHeads, c.headDim)
            _q.wrappedValue = Linear(c.hiddenSize, heads * headDim, bias: false)
            _k.wrappedValue = Linear(c.hiddenSize, kvHeads * headDim, bias: false)
            _v.wrappedValue = Linear(c.hiddenSize, kvHeads * headDim, bias: false)
            _o.wrappedValue = Linear(heads * headDim, c.hiddenSize, bias: false)
        }
        func callAsFunction(_ x: MLXArray, cos: MLXArray, sin: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?) -> MLXArray {
            let n = x.dim(1)
            func split(_ y: MLXArray, _ count: Int) -> MLXArray { y.reshaped(1, n, count, headDim).transposed(0, 2, 1, 3) }
            func turned(_ y: MLXArray) -> MLXArray { y * cos + rotateHalf(y) * sin }
            let y = attentionWithCacheUpdate(queries: turned(split(q(x), heads)), keys: turned(split(k(x), kvHeads)), values: split(v(x), kvHeads),
                                             cache: cache, scale: pow(Float(headDim), -0.5), mask: mask)
            return o(y.transposed(0, 2, 1, 3).reshaped(1, n, -1))
        }
    }

    fileprivate final class TextMLP: Module {
        @ModuleInfo(key: "gate_proj") var gate: Linear
        @ModuleInfo(key: "up_proj") var up: Linear
        @ModuleInfo(key: "down_proj") var down: Linear
        init(_ c: Configuration) {
            _gate.wrappedValue = Linear(c.hiddenSize, c.intermediateSize, bias: false)
            _up.wrappedValue = Linear(c.hiddenSize, c.intermediateSize, bias: false)
            _down.wrappedValue = Linear(c.intermediateSize, c.hiddenSize, bias: false)
        }
        func callAsFunction(_ x: MLXArray) -> MLXArray { down(silu(gate(x)) * up(x)) }
    }

    fileprivate final class TextLayer: Module {
        @ModuleInfo(key: "input_layernorm") var norm1: RMSNorm
        @ModuleInfo(key: "self_attn") var attention: TextAttention
        @ModuleInfo(key: "post_attention_layernorm") var norm2: RMSNorm
        @ModuleInfo var mlp: TextMLP
        init(_ c: Configuration) {
            _norm1.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.normEps)
            _attention.wrappedValue = TextAttention(c)
            _norm2.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.normEps)
            _mlp.wrappedValue = TextMLP(c)
        }
        func callAsFunction(_ x: MLXArray, cos: MLXArray, sin: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?) -> MLXArray {
            let h = x + attention(norm1(x), cos: cos, sin: sin, mask: mask, cache: cache)
            return h + mlp(norm2(h))
        }
    }

    fileprivate final class TextStack: Module {
        @ModuleInfo(key: "embed_tokens") var embed: Embedding
        let layers: [TextLayer]
        @ModuleInfo var norm: RMSNorm
        init(_ c: Configuration) {
            layers = (0 ..< c.layers).map { _ in TextLayer(c) }
            super.init()
            _embed.wrappedValue = Embedding(embeddingCount: c.vocabularySize, dimensions: c.hiddenSize)
            _norm.wrappedValue = RMSNorm(dimensions: c.hiddenSize, eps: c.normEps)
        }
    }

    final class TextModel: Module {
        private let sections: [Int]
        private let _angles: MLXArray
        @ModuleInfo fileprivate var model: TextStack
        @ModuleInfo(key: "lm_head") fileprivate var head: Linear

        init(_ c: Configuration) {
            sections = c.rope.sections
            _angles = inverseFrequencies(c.headDim, base: c.ropeTheta)
            super.init()
            _model.wrappedValue = TextStack(c)
            _head.wrappedValue = Linear(c.hiddenSize, c.vocabularySize, bias: false)
        }

        func embed(_ tokens: MLXArray) -> MLXArray { rows(model.embed, tokens) }

        /// Scores du signe qui suit le **dernier** jeton reçu : les autres ne servent pas et coûteraient des centaines de
        /// mégaoctets sur une grande image.
        /// - Parameter positions: trois axes, `[3, longueur]`.
        func callAsFunction(_ embeddings: MLXArray, positions: MLXArray, cache: [KVCache]?, observe: ((Int, MLXArray) -> Void)? = nil) -> MLXArray {
            let all = positions[.ellipsis, .newAxis].asType(.float32) * _angles
            // Les fréquences sont partagées entre temps, hauteur et largeur, par tranches.
            var start = 0
            let parts = sections.enumerated().map { axis, size -> MLXArray in
                defer { start += size }
                return all[axis, 0..., start ..< start + size]
            }
            let turn = concatenated(parts + parts, axis: -1)
            let cos = MLX.cos(turn).asType(embeddings.dtype), sin = MLX.sin(turn).asType(embeddings.dtype)
            let mask = createAttentionMask(h: embeddings, cache: cache?.first)
            var h = embeddings
            for (i, layer) in model.layers.enumerated() {
                h = layer(h, cos: cos, sin: sin, mask: mask, cache: cache?[i])
                observe?(i, h)
            }
            return head(model.norm(h[0..., (-1)..., 0...]))
        }
    }
}

/// Modèle complet, tel que le chargeur commun l'emploie. Une image, une consigne, un cache neuf par lecture.
final class PaddleOCRVLModel: Module, VLMModel, KVCacheDimensionProvider {
    private static let delta = LMOutput.Key<MLXArray>("paddleocrvl.delta")
    let configuration: PaddleOCRVL.Configuration
    let kvHeads: [Int]
    @ModuleInfo var visual: PaddleOCRVL.VisionModel
    @ModuleInfo(key: "language_model") var language: PaddleOCRVL.TextModel

    /// Aucun entraînement dans l'app.
    var loraLayers: [Module] { [] }

    init(_ c: PaddleOCRVL.Configuration) throws {
        guard c.isSupported else { throw PaddleOCRVL.Failure.unsupportedConfiguration }
        configuration = c
        kvHeads = Array(repeating: c.kvHeads, count: c.layers)
        super.init()
        _visual.wrappedValue = PaddleOCRVL.VisionModel(c.vision, output: c.hiddenSize)
        _language.wrappedValue = PaddleOCRVL.TextModel(c)
    }

    /// Les poids publiés portent déjà les noms et l'ordre de MLX.
    func sanitize(weights: [String: MLXArray]) -> [String: MLXArray] { weights }

    /// Texte et image réunis, avec leurs positions.
    func merged(_ input: LMInput) throws -> (embeddings: MLXArray, positions: MLXArray, delta: Int) {
        guard let image = input.image, let frames = image.frames, frames.count == 1, frames[0].t == 1 else { throw PaddleOCRVL.Failure.image }
        let grid = frames[0], tokens = input.text.tokens.asArray(Int32.self).map { Int($0) }
        guard image.pixels.dim(0) == grid.h * grid.w else { throw PaddleOCRVL.Failure.image }
        let place = try PaddleOCRVL.positions(tokens: tokens, imageToken: configuration.imageToken, gridHeight: grid.h, gridWidth: grid.w)
        let seen = visual(image.pixels, gridHeight: grid.h, gridWidth: grid.w)
        let text = language.embed(MLXArray(tokens.map { Int32($0) })[.newAxis, 0...])
        let start = tokens.firstIndex(of: configuration.imageToken)!, end = start + seen.dim(0)
        let embeddings = concatenated([text[0..., ..<start], seen[.newAxis].asType(text.dtype), text[0..., end...]], axis: 1)
        return (embeddings, MLXArray(place.axes.flatMap { $0 }, [3, tokens.count]), place.delta)
    }

    func prepare(_ input: LMInput, cache: [any KVCache], state: LMOutput.State?, prefill: PrefillParameters) throws -> PrepareResult {
        guard cache.count == configuration.layers, cache.allSatisfy({ $0.offset == 0 }) else { throw PaddleOCRVL.Failure.warmCache }
        let (embeddings, positions, delta) = try merged(input)
        let total = embeddings.dim(1)
        // L'image est regardée avant d'ouvrir le texte : les deux pics de mémoire ne s'additionnent pas.
        eval(embeddings)
        try Task.checkCancellation()
        let done = try prefill.forEachChunk(total: total) { range in
            _ = language(embeddings[0..., range], positions: positions[0..., range], cache: cache)
            asyncEval(cache)
        }
        let logits = language(embeddings[0..., done...], positions: positions[0..., done...], cache: cache)
        prefill.progress?(total, total)
        var state = LMOutput.State()
        state[Self.delta] = MLXArray(Int32(delta))
        return .logits(LMOutput(logits: logits, state: state))
    }

    func callAsFunction(_ input: LMInput.Text, cache: [any KVCache]?, state: LMOutput.State?) -> LMOutput {
        // Cette méthode du protocole ne peut pas lever d'erreur. Le générateur commun rend toujours l'état et le cache de
        // `prepare` ; sans eux, s'arrêter vaut mieux qu'écrire un texte à de fausses positions.
        guard let delta = state?[Self.delta], let cache, cache.count == configuration.layers else {
            preconditionFailure("PaddleOCR-VL : lecture continuée sans ses positions ou sans son cache")
        }
        let offset = cache[0].offset
        let row = MLXArray(Int32(offset) ..< Int32(offset + input.tokens.dim(-1))) + delta
        let logits = language(language.embed(input.tokens.reshaped(1, -1)), positions: broadcast(row, to: [3, row.dim(0)]), cache: cache)
        return LMOutput(logits: logits, state: state)
    }
}

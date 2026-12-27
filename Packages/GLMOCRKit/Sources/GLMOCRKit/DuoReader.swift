// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXNN
import OCRKit

/// Table des mots décompressée en 32 bits, comme `PaddleOCRVL.rows` : nos forks MLX (iOS 16) y perdent sinon 1,2 %, assez
/// pour changer quelques kanji par page.
final class PreciseEmbedding: QuantizedEmbedding {
    convenience init(_ other: QuantizedEmbedding) {
        self.init(weight: other.weight, scales: other.scales, biases: other.biases, groupSize: other.groupSize, bits: other.bits,
                  mode: other.mode, globalScale: other.globalScale)
    }

    override func callAsFunction(_ x: MLXArray) -> MLXArray { PaddleOCRVL.rows(self, x) }

    /// À refaire sans risque : les tables déjà remplacées sont laissées.
    static func install(in model: Module) {
        let tables = model.leafModules().flattened().compactMap { key, module in module is PreciseEmbedding ? nil : (module as? QuantizedEmbedding).map { (key, PreciseEmbedding($0) as Module) } }
        guard !tables.isEmpty else { return }
        model.update(modules: .unflattened(tables))
    }
}

/// Les deux IA de la lecture à deux (LECTURE-DUO-001), branchées sur `DeepChain` : OvisOCR3 repère et lit, PaddleOCR-VL
/// relit ce qui lui est désigné. Un seul modèle en mémoire à la fois (`GLMModel`), un modèle abîmé est refusé avant
/// d'être chargé.
public struct DuoReader: Sendable {
    let store: ModelStore

    /// Kit Rapide : OvisOCR3 ne désigne rien à Paddle, qui n'est alors jamais chargé.
    let alone: Bool

    public init(store: ModelStore = .shared, alone: Bool = false) { self.store = store; self.alone = alone }

    // MARK: - OvisOCR3

    /// Rendu commun aux deux IA : assez fin pour les petites cases d'un tableau.
    static let pageSide = 3000
    static let zoneSide = 1600
    /// Les deux tailles d'une page (`DeepReading.structure`) : la seconde est toujours plus petite, même pour une petite image.
    static func sides(_ image: CGImage) -> [Int] {
        let long = min(zoneSide, max(image.width, image.height))
        return [long, long * 22 / 25]
    }

    public func first(_ input: OCRInput) async throws -> DeepReading.Exchange {
        let image = try Self.render(input)
        return try await using(.ovisocr3, memory: 2_400) { container in
            await container.perform { PreciseEmbedding.install(in: $0.model) }
            // Réponse coupée, en boucle ou sans aucune place valable, aux deux tailles : une partie de la page manquerait, sans que
            // rien ne le montre. La page est en erreur, et ce qui était déjà enregistré pour elle reste. Une page blanche (`[]`) passe.
            let found = try await DeepReading.structure(sides: Self.sides(image)) { side in
                try Task.checkCancellation()
                return try await Self.read(Self.forOvis(image, side: side), prompt: Self.structurePrompt, maxTokens: 6000, container: container)
            }
            guard let found else {
                throw OCRError.engineFailed(String(localized: "OvisOCR3 n'a pas pu lire toute la page.", bundle: .main))
            }
            var page = DeepReading.Exchange(state: .ok, zones: found.zones)
            page.refused = found.refused
            for (k, zone) in found.zones.enumerated() where zone.isPicture {
                try Task.checkCancellation()
                guard let crop = Self.crop(image, zone.box) else { continue }
                page.pictures[k] = try await Self.read(Self.forOvis(crop), prompt: Self.plainPrompt, maxTokens: 900, container: container)
            }
            page.wanted = alone ? [] : DeepReading.wanted(found.zones) { zone in Self.crop(image, zone.box).map(RubyDetector.hasRuby) ?? false }
            return page
        }
    }

    // MARK: - Paddle

    public func second(_ input: OCRInput, _ page: DeepReading.Exchange) async throws -> [Int: DeepReading.Reading] {
        let image = try Self.render(input)
        await PaddleOCRVL.register()
        return try await using(.paddleocrvl, memory: 2_200) { container in
            var out: [Int: DeepReading.Reading] = [:]
            for k in page.wanted where page.zones.indices.contains(k) {
                try Task.checkCancellation()
                let zone = page.zones[k]
                guard let crop = Self.crop(image, zone.box) else { continue }
                let instruction: PaddleOCRVL.Instruction = zone.isTable ? .table : .text
                out[k] = try await Self.read(Self.scaled(crop, to: Self.zoneSide), prompt: instruction.rawValue, maxTokens: zone.isTable ? 3000 : 900, container: container)
            }
            return out
        }
    }

    public func release(_ stage: DeepChain.Stage) async {
        await GLMModel.shared.unload(directory: store.directory(stage == .first ? .ovisocr3 : .paddleocrvl))
    }

    // MARK: - Modèles

    /// Prête le modèle. Juste avant un chargement seulement : fichiers entiers et mémoire libre vérifiés.
    private func using<T>(_ spec: ModelSpec, memory megabytes: UInt64, _ body: (ModelContainer) async throws -> T) async throws -> T {
        guard store.isInstalled(spec) else { throw OCRError.modelMissing(spec.title) }
        let directory = store.directory(spec)
        if await GLMModel.shared.status().loaded != directory {
            try Self.check(spec, store: store)
            // Un autre modèle (chat, OvisOCR2) rend d'abord sa mémoire, sinon elle serait comptée comme occupée.
            await GLMModel.shared.unloadIfIdle()
            if let free = PageVLMReader.availableMemory(), free < megabytes * 1_048_576 {
                throw OCRError.engineFailed(String(localized: "Pas assez de mémoire libre pour \(spec.title) (\(free / 1_048_576) Mo libres). Ferme les autres apps et réessaie.", bundle: .main))
            }
        }
        return try await GLMModel.using(directory: directory, extraEOSTokens: []) { container in
            try await withError { try await body(container) }
        }
    }

    /// Fichier tronqué ou réglages illisibles : refusés ici. Le chargeur commun, lui, arrêterait l'app sur un
    /// `tokenizer.json` abîmé. L'empreinte complète est déjà contrôlée au téléchargement.
    static func check(_ spec: ModelSpec, store: ModelStore) throws {
        for file in spec.files {
            let url = store.url(spec, file.name)
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
            var sound = size == file.size
            // Les petits fichiers sont relus en entier : même taille ne veut pas dire même contenu.
            if sound, file.size < 50_000_000, let expected = file.sha256 { sound = try ModelStore.sha256(of: url) == expected }
            guard sound else { throw ModelStore.StoreError.badChecksum(file.name) }
        }
    }

    /// Texte complet d'une réponse. Paddle écrit les kanji rares en octets (`<0xE6>`) ; le décodeur de la bibliothèque jette
    /// ceux qui terminent la réponse (« 19歳 » devenait « 19 »). Ils sont donc remis en texte ici.
    static func wholeText(_ tokens: [Int], tokenizer: any Tokenizer) -> String {
        var bytes: [UInt8] = []
        for token in tokens.reversed() {
            guard let name = tokenizer.convertIdToToken(token), name.hasPrefix("<0x"), name.hasSuffix(">"), name.count == 6,
                  let byte = UInt8(name.dropFirst(3).dropLast(), radix: 16) else { break }
            bytes.append(byte)
        }
        return tokenizer.decode(tokenIds: Array(tokens.dropLast(bytes.count))) + (String(bytes: bytes.reversed(), encoding: .utf8) ?? "")
    }

    /// Une image → texte, sans hasard. Arrêtée dès que le texte tourne en boucle, sans attendre la limite.
    static func read(_ image: CGImage, prompt: String, maxTokens: Int, container: ModelContainer) async throws -> DeepReading.Reading {
        var request = UserInput(chat: [.user(prompt, images: [.ciImage(CIImage(cgImage: image))])], additionalContext: ["enable_thinking": false])
        // La bibliothèque plafonne sinon toute image à 1 280 jetons : une page perdrait un tiers de ses points, et des kanji
        // seraient confondus. Le plafond utile est déjà posé ici par `zoneSide`.
        request.processing.maxPixels = zoneSide * zoneSide
        let input = request
        return try await container.perform { context in
            let prepared = try await OCRThreadInstrumentation.measureAsync(.aiPrepare) { try await context.processor.prepare(input: input) }
            var looped = false, all: [Int] = []
            _ = try OCRThreadInstrumentation.measure(.aiGenerate) {
                try MLXLMCommon.generate(input: prepared, parameters: GenerateParameters(maxTokens: maxTokens, temperature: 0), context: context) { (tokens: [Int]) in
                    all = tokens
                    if Task.isCancelled { return .stop }
                    if tokens.count % 16 == 0, DeepReading.loops(context.tokenizer.decode(tokenIds: Array(tokens.suffix(240)))) {
                        looped = true
                        return .stop
                    }
                    return .more
                }
            }
            // Arrêt demandé : le texte est partiel, l'appelant ne doit pas le recevoir comme une lecture.
            try Task.checkCancellation()
            let text = wholeText(all, tokenizer: context.tokenizer)
            if looped || DeepReading.loops(text) { return .init(text: DeepReading.withoutLoop(text), state: .loop) }
            return .init(text: text, state: all.count >= maxTokens ? .cut : .ok)
        }
    }

    // MARK: - Images

    private static func render(_ input: OCRInput) throws -> CGImage {
        switch input {
        case .pdfPage(let url, let index, let rotation):
            return try PageRenderer.render(url: url, pageIndex: index, longSide: pageSide, additionalRotation: rotation)
        case .image(let image): return image
        }
    }

    /// Zone découpée avec 12 points de marge, comme au banc ; `nil` si elle est trop petite pour être lue.
    static func crop(_ image: CGImage, _ box: [Int], margin: Int = 12) -> CGImage? {
        guard box.count == 4, box.allSatisfy({ (0...1000).contains($0) }) else { return nil }
        let w = image.width, h = image.height
        let x0 = max(0, box[0] * w / 1000 - margin), y0 = max(0, box[1] * h / 1000 - margin)
        let x1 = min(w, box[2] * w / 1000 + margin), y1 = min(h, box[3] * h / 1000 + margin)
        guard min(x1 - x0, y1 - y0) >= 20 else { return nil }
        return image.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
    }

    /// Image aux dimensions exactes attendues par OvisOCR3 (multiples de 32), réduite par le filtre de `PaddleImage`, celui
    /// de la référence : le filtre de Core Image, plus flou, ferait confondre des kanji proches.
    static func forOvis(_ image: CGImage, side target: Int = zoneSide) throws -> CGImage {
        let factor = min(1, Double(target) / Double(max(image.width, image.height)))
        let height = max(32, (Double(image.height) * factor).rounded()), width = max(32, (Double(image.width) * factor).rounded())
        // Les bornes du modèle (65 536 à 16 777 216 points) : seule la plus petite peut être atteinte ici.
        let grow = max(1, (65_536 / (height * width)).squareRoot())
        func side(_ v: Double) -> Int { Int(grow > 1 ? (v * grow / 32).rounded(.up) : max(1, (v / 32).rounded())) * 32 }
        let resized = PaddleImage.resize(try PaddleImage.rgb(image), height: side(height), width: side(width))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(resized.bytes) as CFData),
              let out = CGImage(width: resized.width, height: resized.height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: resized.width * 3,
                                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil,
                                shouldInterpolate: false, intent: .defaultIntent) else { throw PaddleImage.Failure.drawing }
        return out
    }

    /// Réduit au plus grand côté donné, jamais agrandi.
    static func scaled(_ image: CGImage, to side: Int) -> CGImage {
        let factor = Double(side) / Double(max(image.width, image.height))
        guard factor < 1 else { return image }
        let w = max(28, Int((Double(image.width) * factor).rounded())), h = max(28, Int((Double(image.height) * factor).rounded()))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage() ?? image
    }

    // MARK: - Consignes officielles d'OvisOCR3 (dossier `prompts` du modèle), à employer telles quelles

    static let structurePrompt = """
    Analyze the document structure and extract text content. Return a single JSON array in natural reading order.

    Each element follows this schema:
    `{"bbox": [x_min, y_min, x_max, y_max], "category": "string", "content": "string"}`

    Rules:
    1. The bbox coordinates are integers scaled to [0, 1000).
    2. The category is exactly one of:
    ["abstract", "algorithm", "aside_text", "chart", "content", "display_formula", "doc_title", "figure_title", "footer", "footer_image", "footnote", "formula_number", "header", "header_image", "image", "inline_formula", "number", "paragraph_title", "reference_content", "seal", "table", "text", "vertical_text", "vision_footnote"].
    3. The content formatting depends on category:
    - For "footer_image", "header_image", "image", or "chart": write as an HTML image tag <img src="images/bbox_{x_min}_{y_min}_{x_max}_{y_max}.jpg" />.
    - For "display_formula" or "inline_formula": write in LaTeX.
    - For "table": write as a standard HTML `<table>...</table>`.
    - Otherwise: write in Markdown.
    4. Output must be strictly valid JSON. Properly escape quotes and special characters inside content.
    """
    static let plainPrompt = """
    Read all the text in the image. Directly output the content.

    Rules:
    1. Preserve the original text exactly without translation, paraphrasing, correction, or completion.
    2. Follow the natural human reading order.
    3. Output plain text only. Use spaces and line breaks only to preserve text separation and reading order.
    4. Do not output Markdown, HTML, JSON, bounding boxes, category labels, explanations, or code fences.
    """
}

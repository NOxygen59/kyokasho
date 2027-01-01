// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXVLM
import OCRKit
import ONNXOCRKit

/// GLM-OCR (Zhipu AI, MIT), modèle IA de 0,9 milliard de paramètres, version MLX 4 bits.
/// Il ne donne pas la position du texte : les lignes viennent de PP-OCRv5 (ou d'Apple Vision),
/// puis l'IA relit chaque ligne (« Text Recognition: »). Précis, mais plusieurs secondes par page.
public struct GLMOCREngine: OCREngine {
    public let id = OCREngineID.glmocr
    let store: ModelStore

    public init(store: ModelStore = .shared) {
        self.store = store
    }

    public var isAvailable: Bool { store.isInstalled(.glmocr) }

    public func recognize(_ input: OCRInput) async throws -> OCRPage {
        guard isAvailable else { throw OCRError.modelMissing(ModelSpec.glmocr.title) }
        let start = Date()
        let image: CGImage
        switch input {
        case .pdfPage(let url, let index, let rotation):
            image = try PageRenderer.render(url: url, pageIndex: index, longSide: 3000, additionalRotation: rotation)
        case .image(let cg): image = cg
        }
        // 1. Où sont les lignes (et un premier texte, gardé si l'IA ne répond rien).
        let detector = PPOCREngine(store: store)
        let base = detector.isAvailable ? try await detector.recognize(.image(image))
                                        : try await VisionOCREngine().recognize(.image(image))
        // 2. Relecture de chaque ligne par l'IA.
        let lines: [OCRLine] = try await GLMModel.using(directory: store.directory(.glmocr)) { model in
        var lines: [OCRLine] = []
        // FDR-7 : une génération par ligne → grouper 3-5 lignes voisines par image, découper la réponse par \n. Voir § 6 étape 7.
        for line in base.lines {
            try Task.checkCancellation()
            guard let crop = Self.crop(image, line.box, margin: line.vertical ? 0.5 : 0.15) else { lines.append(line); continue }
            let read = try await GLMModel.read(crop, container: model, maxTokens: max(24, line.text.count * 3 + 8))
            let text = Self.clean(read)
            guard !text.isEmpty else { lines.append(line); continue }
            let charBoxes = text.count == line.text.count && line.charBoxes.count == text.count
                ? line.charBoxes : CharacterLayout.proportional(text, in: line.box, vertical: line.vertical)
            lines.append(OCRLine(text: text, box: line.box, charBoxes: charBoxes, measuredCharBoxes: false,
                                 vertical: line.vertical, confidence: line.confidence))
        }
        return lines
        }
        return OCRPage(engine: id, lines: lines, durationMs: Int(Date().timeIntervalSince(start) * 1000))
    }

    /// Relit par l'IA **seulement** les lignes données d'un résultat existant (lignes douteuses) ; les autres
    /// restent telles quelles. Une ligne relue n'est plus douteuse.
    public func reread(_ page: OCRPage, lines indices: [Int], input: OCRInput) async throws -> OCRPage {
        guard isAvailable else { throw OCRError.modelMissing(ModelSpec.glmocr.title) }
        let image: CGImage
        switch input {
        case .pdfPage(let url, let index, let rotation):
            image = try PageRenderer.render(url: url, pageIndex: index, longSide: 3000, additionalRotation: rotation)
        case .image(let cg): image = cg
        }
        return try await GLMModel.using(directory: store.directory(.glmocr)) { model in
        var page = page
        for i in indices where page.lines.indices.contains(i) {
            try Task.checkCancellation()
            let line = page.lines[i]
            guard let crop = Self.crop(image, line.box, margin: line.vertical ? 0.5 : 0.15) else { continue }
            let text = Self.clean(try await GLMModel.read(crop, container: model, maxTokens: max(24, line.text.count * 3 + 8)))
            guard !text.isEmpty else { continue }
            if text != line.text {
                page.lines[i].text = text
                if text.count != line.charBoxes.count {
                    page.lines[i].charBoxes = CharacterLayout.proportional(text, in: line.box, vertical: line.vertical)
                    page.lines[i].measuredCharBoxes = false
                }
            }
            page.lines[i].doubt = []
        }
        page.reread = true
        return page
        }
    }

    /// Ligne découpée avec une marge (l'IA lit mieux avec de l'air autour ; plus large pour les colonnes).
    static func crop(_ image: CGImage, _ box: NormBox, margin fraction: Double) -> CGImage? {
        let w = Double(image.width), h = Double(image.height)
        let margin = min(box.w * w, box.h * h) * fraction + 2
        let rect = CGRect(x: box.x * w - margin, y: box.y * h - margin, width: box.w * w + 2 * margin, height: box.h * h + 2 * margin)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        guard rect.width >= 4, rect.height >= 4 else { return nil }
        return image.cropping(to: rect)
    }

    /// Texte brut : sans balises du modèle, sans mise en forme Markdown, sur une ligne.
    static func clean(_ s: String) -> String {
        var t = s
        for tag in ["<|end_of_box|>", "<|begin_of_box|>", "<|endoftext|>", "<|user|>", "<|assistant|>"] {
            t = t.replacingOccurrences(of: tag, with: "")
        }
        // Le modèle ouvre parfois un bloc de code Markdown après le texte : on coupe là.
        if let fence = t.range(of: "```") { t = String(t[..<fence.lowerBound]) }
        t = t.replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
        while let first = t.first, "#*>-".contains(first) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
        return t.replacingOccurrences(of: "**", with: "")
    }

    /// Libère la mémoire (≈ 1,5 Go) : avertissement mémoire, modèle supprimé.
    public static func unload() async { await GLMModel.shared.unload() }

    /// État des modèles MLX (un seul chargé à la fois).
    public static func status() async -> AIModelStatus { await GLMModel.shared.status() }

    /// Libère ce modèle s'il est chargé (bouton « Décharger » des Réglages).
    public static func unload(directory: URL) async { await GLMModel.shared.unload(directory: directory) }

    /// Libère le modèle seulement si aucune lecture n'est en cours (retour à la bibliothèque, app en arrière-plan).
    public static func unloadIfIdle() async { await GLMModel.shared.unloadIfIdle() }
}

public struct AIModelStatus: Sendable {
    public let loaded: URL?
    public let loading: URL?
    /// Une lecture (ou le chat) s'en sert en ce moment.
    public let inUse: Bool
    public let lastUse: [URL: Date]
    /// Mémoire du GPU tenue par MLX (poids et calculs) et cache de travail, en Mo.
    public let gpuActiveMB: Int
    public let gpuCacheMB: Int
}

/// Modèle chargé à la demande (chargement ≈ quelques secondes), libéré après `idleDelay` sans lecture.
/// Façade sans isolation propre (E4 L11) : l'état et les décisions sont dans l'acteur `ModelSlot` ; ici, seulement les
/// effets MLX et la transmission directe de chaque appel.
final class GLMModel: Sendable {
    static let shared = GLMModel()
    /// Sans lecture pendant ce temps, le modèle est libéré (≈ 1,5 à 3 Go rendus à l'iPad).
    static let idleDelay: Duration = .seconds(45)
    private let slot = ModelSlot<ModelContainer>(effects: .init(
        load: { directory, extraEOSTokens in
            // Jamais en même temps que la voix de l'app (PLAN-VOIX-001) : elle est arrêtée et ses réseaux libérés d'abord,
            // et aucune voix ne démarre avant la fin réelle de ce chargement.
            try await HeavyModelGate.shared.whileLoadingModel {
                #if targetEnvironment(simulator)
                // Même limite que `gpu` ci-dessous : une erreur affichée plutôt qu'un arrêt de l'app.
                throw OCRError.engineFailed("L'IA locale ne fonctionne pas au simulateur.")
                #else
                // Fin de réponse GLM : <|endoftext|> (59246) et <|user|> (59253), cf. `eos_token_id` du modèle.
                let configuration = ModelConfiguration(directory: directory, extraEOSTokens: extraEOSTokens)
                if TextModel.reads(directory) { return try await TextModel.load(configuration) }
                return try await VLMModelFactory.shared.loadContainer(from: LocalOnly(), using: TransformersTokenizerLoader(), configuration: configuration)
                #endif
            }
        },
        // Mémoire GPU de travail limitée : l'iPad garde de la place pour le reste de l'app.
        prepare: {
            #if !targetEnvironment(simulator)
            MLX.GPU.set(cacheLimit: 256 * 1024 * 1024)
            #endif
        },
        clearCache: {
            #if !targetEnvironment(simulator)
            MLX.GPU.clearCache()
            #endif
        },
        idleSleep: { try? await Task.sleep(for: GLMModel.idleDelay) },
        gpu: {
            #if targetEnvironment(simulator)
            // Le simulateur n'a pas de Metal pour MLX : lire sa mémoire fait planter l'app au lancement (abort dans
            // `mlx::core::metal::Device`). Le simulateur sert aux tests d'interface ; l'IA locale se teste sur l'iPad.
            (0, 0)
            #else
            (MLX.GPU.activeMemory / 1_048_576, MLX.GPU.cacheMemory / 1_048_576)
            #endif
        },
        sink: .app))

    /// Un seul modèle en mémoire à la fois (GLM-OCR ou OvisOCR2) : changer de dossier libère l'autre.
    func container(directory: URL, extraEOSTokens: Set<String> = ["<|endoftext|>", "<|user|>", "<|observation|>"]) async throws -> ModelContainer {
        try await slot.container(directory: directory, extraEOSTokens: extraEOSTokens)
    }

    /// Prête le modèle à `body` le temps d'une lecture : compté comme utilisé, puis cache GPU vidé et libération
    /// programmée après `idleDelay` si plus personne ne s'en sert.
    static func using<T>(directory: URL, extraEOSTokens: Set<String> = ["<|endoftext|>", "<|user|>", "<|observation|>"],
                         _ body: (ModelContainer) async throws -> T) async throws -> T {
        let container = try await shared.acquire(directory: directory, extraEOSTokens: extraEOSTokens)
        do {
            let result = try await body(container)
            await shared.release()
            return result
        } catch {
            await shared.release()
            throw error
        }
    }

    func acquire(directory: URL, extraEOSTokens: Set<String>) async throws -> ModelContainer {
        try await slot.acquire(directory: directory, extraEOSTokens: extraEOSTokens)
    }

    func acquireIfFree(directory: URL) async throws -> ModelContainer { try await slot.acquireIfFree(directory: directory) }

    func requireFree(for directory: URL) async throws { try await slot.requireFree(for: directory) }

    func release() async { await slot.release() }

    func unloadIfIdle() async { await slot.unloadIfIdle() }

    func status() async -> AIModelStatus { await slot.status() }

    /// Libère le modèle (tous, ou seulement s'il s'agit de `directory`).
    func unload(directory: URL? = nil) async { await slot.unload(directory: directory) }

    /// Une ligne d'image → texte (décodage glouton, température 0).
    static func read(_ image: CGImage, container: ModelContainer, maxTokens: Int) async throws -> String {
        // `UserInput(prompt:images:)` de la 2.29.3 perd les images : on passe par `chat`.
        let input = UserInput(chat: [.user("Text Recognition:", images: [.ciImage(CIImage(cgImage: image))])])
        // Erreur MLX pendant la lecture → erreur Swift (pas d'arrêt de l'app).
        return try await withError { try await container.perform { context in
            let prepared = try await context.processor.prepare(input: input)
            let result = try MLXLMCommon.generate(
                input: prepared, parameters: GenerateParameters(maxTokens: maxTokens, temperature: 0), context: context
            ) { (_: [Int]) in Task.isCancelled ? .stop : .more }
            return result.output
        } }
    }
}

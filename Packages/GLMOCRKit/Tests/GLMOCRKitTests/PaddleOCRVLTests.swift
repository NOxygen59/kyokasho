// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import GLMOCRKit
import CoreImage
import MLX
import MLXLMCommon
import MLXVLM
import XCTest

/// PaddleOCR-VL comparé étage par étage aux témoins Python (PADDLE-APP-001, P1 à P3). Les témoins viennent de pages
/// tierces : ils restent hors du dépôt. Sans ces deux dossiers, les tests sont ignorés :
/// `KYOKASHO_PADDLE=<modèle> KYOKASHO_PADDLE_TEMOINS=<témoins> swift test --filter PaddleOCRVLTests`.
final class PaddleOCRVLTests: XCTestCase {
    private struct Witnesses: Decodable {
        struct Zone: Decodable {
            let nom: String, consigne: String, texte: String, jetons_ecart: Int?, jetons_ecart_candidats: [Int]?
        }
        struct Sample: Decodable { let texte: String, jetons: [Int], retour: String }
        let zones: [Zone], tokenizer: [Sample]
    }

    /// Un seul chargement pour toute la classe.
    private static var loaded: ModelContext?

    private func setup() async throws -> (model: PaddleOCRVLModel, context: ModelContext, witnesses: Witnesses, folder: URL) {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KYOKASHO_PADDLE"], let witnesses = env["KYOKASHO_PADDLE_TEMOINS"] else { throw XCTSkip("modèle ou témoins absents") }
        let folder = URL(fileURLWithPath: witnesses)
        if Self.loaded == nil {
            await PaddleOCRVL.register()
            Self.loaded = try await VLMModelFactory.shared.load(from: LocalOnly(), using: TransformersTokenizerLoader(),
                                                                configuration: ModelConfiguration(directory: URL(fileURLWithPath: path)))
        }
        let context = Self.loaded!
        return (try XCTUnwrap(context.model as? PaddleOCRVLModel), context,
                try JSONDecoder().decode(Witnesses.self, from: Data(contentsOf: folder.appendingPathComponent("temoins.json"))), folder)
    }

    override class func tearDown() { loaded = nil }

    /// Lit un témoin en entier : une lecture de disque laissée en attente bloquerait un calcul graphique en cours.
    private func witness(_ zone: String, in folder: URL) throws -> [String: MLXArray] {
        let t = try loadArrays(url: folder.appendingPathComponent(zone + ".safetensors"))
        eval(Array(t.values))
        return t
    }

    /// Écart relatif : longueur de la différence sur longueur du témoin.
    private func gap(_ a: MLXArray, _ b: MLXArray) -> Float {
        guard a.size == b.size else { return .infinity }
        let x = a.asType(.float32).reshaped(-1), y = b.asType(.float32).reshaped(-1)
        return (sqrt(sum(square(x - y))) / sqrt(sum(square(y)))).item(Float.self)
    }

    private func image(_ t: [String: MLXArray]) -> PaddleImage.RGB {
        let a = t["entree.image"]!
        return .init(width: a.dim(1), height: a.dim(0), bytes: a.asArray(UInt8.self))
    }

    private func input(_ t: [String: MLXArray]) -> LMInput {
        let grid = t["entree.grille"]!.asArray(Int32.self).map { Int($0) }
        return LMInput(text: .init(tokens: t["entree.jetons"]!), image: .init(pixels: t["entree.pixels"]!.squeezed(axis: 0), frames: [THW(grid[0], grid[1], grid[2])]))
    }

    /// P1 : mêmes mots découpés, mêmes pixels, mêmes jetons.
    func testInputs() async throws {
        let (_, context, witnesses, folder) = try await setup()
        for sample in witnesses.tokenizer {
            XCTAssertEqual(context.tokenizer.encode(text: sample.texte, addSpecialTokens: false), sample.jetons, sample.texte)
            XCTAssertEqual(context.tokenizer.decode(tokenIds: sample.jetons, skipSpecialTokens: false), sample.retour)
        }
        let processor = try XCTUnwrap(context.processor as? PaddleOCRVL.Processor)
        XCTAssertEqual(witnesses.zones.count, 12)
        for zone in witnesses.zones {
            let t = try witness(zone.nom, in: folder)
            let made = try processor.prepare(image(t), instruction: XCTUnwrap(.init(rawValue: zone.consigne)))
            XCTAssertEqual(made.text.tokens.asArray(Int32.self), t["entree.jetons"]!.asArray(Int32.self), zone.nom)
            let expected = t["entree.pixels"]!.reshaped(-1), pixels = made.image!.pixels.reshaped(-1)
            guard pixels.size == expected.size else { XCTFail("\(zone.nom) : taille"); continue }
            XCTAssertLessThan(abs(pixels - expected).max().item(Float.self), 1e-5, zone.nom)
        }
    }

    /// P2 (vue) et P3 (positions, texte, premiers scores), étage par étage, chacun avec l'entrée du témoin.
    ///
    /// Les deux précisions se jugent contre les témoins en calcul large (`temoins32`), les plus proches du calcul exact.
    /// - 32 bits : presque plus d'arrondi, une erreur du portage se voit. C'est ce contrôle qui prouve la fidélité.
    /// - 16 bits, employés par l'app : le portage ne doit pas s'éloigner du calcul large plus que Python en 16 bits
    ///   (`bruit.json`), en moyenne sur les douze zones : zone par zone, l'arrondi varie au hasard. Ce contrôle borne la perte ; il ne prouve pas à lui seul la fidélité.
    private func checkStages(model: PaddleOCRVLModel, expected: URL, inputs: URL, zones: [String], limit: Float?) throws -> [String: [Float]] {
        var all: [String: [Float]] = [:]
        for zone in zones {
            let given = try witness(zone, in: inputs)
            let t = try witness(zone, in: expected), input = input(given), grid = input.image!.frames![0]
            var gaps: [String: Float] = [:]
            let seen = model.visual(input.image!.pixels, gridHeight: grid.h, gridWidth: grid.w) { layer, h in
                let name = layer < 0 ? "vue.depart" : String(format: "vue.couche.%02d", layer)
                if let expected = t[name] { gaps[name] = self.gap(h, expected) }
            }
            gaps["vue.sortie"] = gap(seen, t["vue.sortie"]!)
            let merged = try model.merged(input)
            XCTAssertEqual(merged.positions.asArray(Int32.self), t["texte.positions"]!.asArray(Int32.self), zone)
            XCTAssertEqual(merged.delta, t["texte.delta"]!.item(Int.self), zone)
            gaps["texte.depart"] = gap(merged.embeddings, t["texte.depart"]!)
            let start = t["texte.depart"]!.asType(merged.embeddings.dtype)
            let logits = model.language(start, positions: merged.positions, cache: try model.newCache(parameters: nil)) { layer, h in
                let name = String(format: "texte.couche.%02d", layer)
                if let expected = t[name] { gaps[name] = self.gap(h, expected) }
            }
            gaps["scores"] = gap(logits, t["sortie.scores"]![0])
            print("PADDLE", zone, merged.embeddings.dtype, gaps.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.4f%%", $0.value * 100))" }.joined(separator: " "))
            XCTAssertEqual(gaps.count, 10, zone)
            for (name, value) in gaps {
                all[name, default: []].append(value)
                if let limit { XCTAssertLessThan(value, limit, "\(zone) \(name)") }
            }
        }
        return all
    }

    /// La suite de la lecture, par `prepare` puis signe après signe, en imposant les signes du témoin : même choix à chaque
    /// pas, fin comprise, et mêmes scores à tous les pas gardés. Deux remplissages, dont un coupé au milieu de l'image.
    private func checkContinuation(model: PaddleOCRVLModel, expected t: [String: MLXArray], input: LMInput, zone: String) throws {
        let tokens = t["sortie.jetons"]!.asArray(Int32.self), kept = t["sortie.pas"]!.asArray(Int32.self).map { Int($0) }
        XCTAssertEqual(tokens.last, 2, zone)
        for step in [512, 97] {
            let cache = try model.newCache(parameters: nil)
            guard case .logits(var output) = try model.prepare(input, cache: cache, state: nil, prefill: .init(stepSize: step)) else { return XCTFail(zone) }
            var worst: Float = 0, wrong = 0
            for (i, token) in tokens.enumerated() {
                if argMax(output.logits.reshaped(-1)).item(Int32.self) != token { wrong += 1 }
                if let row = kept.firstIndex(of: i) { worst = max(worst, gap(output.logits, t["sortie.scores"]![row])) }
                if i + 1 < tokens.count { output = model(.init(tokens: MLXArray([token])[.newAxis]), cache: cache, state: output.state) }
            }
            print("PADDLE", zone, "suite, remplissage \(step) : \(tokens.count) pas, \(kept.count) comparés, pire écart", String(format: "%.4f%%", worst * 100))
            XCTAssertEqual(wrong, 0, zone)
            XCTAssertLessThan(worst, 0.0001, zone)
        }
    }

    func testStagesInWidePrecision() async throws {
        let (_, _, witnesses, folder) = try await setup()
        let path = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KYOKASHO_PADDLE"]!)
        let context = try await VLMModelFactory.shared.load(from: LocalOnly(), using: TransformersTokenizerLoader(), configuration: ModelConfiguration(directory: path))
        let model = try XCTUnwrap(context.model as? PaddleOCRVLModel)
        model.apply { $0.dtype == .bfloat16 ? $0.asType(.float32) : $0 }
        _ = try checkStages(model: model, expected: folder.deletingLastPathComponent().appendingPathComponent("temoins32"), inputs: folder,
                            zones: witnesses.zones.map(\.nom), limit: 0.0001)
        for zone in witnesses.zones {
            let wide = folder.deletingLastPathComponent().appendingPathComponent("temoins32")
            try checkContinuation(model: model, expected: witness(zone.nom, in: wide), input: input(witness(zone.nom, in: folder)), zone: zone.nom)
        }
    }

    func testStagesInNormalPrecision() async throws {
        let (model, _, witnesses, folder) = try await setup()
        let noise = try JSONDecoder().decode([String: [String: Noise]].self, from: Data(contentsOf: folder.deletingLastPathComponent().appendingPathComponent("temoins32/bruit.json")))
        let gaps = try checkStages(model: model, expected: folder.deletingLastPathComponent().appendingPathComponent("temoins32"), inputs: folder,
                                   zones: witnesses.zones.map(\.nom), limit: nil)
        for (name, values) in gaps.sorted(by: { $0.key < $1.key }) {
            let ours = values.reduce(0, +) / Float(values.count), python = noise.values.compactMap { $0[name]?.value }.reduce(0, +) / Float(noise.count)
            print("PADDLE 16 bits, moyenne", name, String(format: "app %.3f%%, Python %.3f%%", ours * 100, python * 100))
            XCTAssertLessThan(ours, python * 1.25, name)
        }
    }

    /// `bruit.json` mêle des nombres et un vrai/faux.
    private struct Noise: Decodable {
        let value: Float
        init(from decoder: Decoder) throws { value = (try? decoder.singleValueContainer().decode(Float.self)) ?? 0 }
    }

    /// P3 : la lecture complète par le chemin de l'app (processeur, cache, génération), jeton par jeton.
    func testReads() async throws {
        let (_, context, witnesses, folder) = try await setup()
        for zone in witnesses.zones {
            let t = try witness(zone.nom, in: folder)
            let expected = t["sortie.jetons"]!.asArray(Int32.self).map { Int($0) }, margins = t["sortie.marges"]!.asArray(Float.self)
            let png = try XCTUnwrap(CIImage(contentsOf: folder.appendingPathComponent(zone.nom + ".png")))
            let prepared = try await context.processor.prepare(input: UserInput(chat: [.user(zone.consigne, images: [.ciImage(png)])]))
            // Le même chemin que l'app, depuis le fichier image : mêmes jetons, mêmes pixels.
            XCTAssertEqual(prepared.text.tokens.asArray(Int32.self), t["entree.jetons"]!.asArray(Int32.self), zone.nom)
            XCTAssertEqual(prepared.image!.pixels.size, t["entree.pixels"]!.size, zone.nom)
            XCTAssertLessThan(abs(prepared.image!.pixels.reshaped(-1) - t["entree.pixels"]!.reshaped(-1)).max().item(Float.self), 1e-5, zone.nom)
            for (source, made) in [("pixels du témoin", input(t)), ("pixels de l'app", prepared)] {
                var tokens: [Int] = []
                let start = Date()
                MLX.GPU.resetPeakMemory()
                let result = try MLXLMCommon.generate(input: made, parameters: GenerateParameters(maxTokens: 3000, temperature: 0), context: context) { (all: [Int]) in
                    tokens = all
                    return .more
                }
                let end = expected.filter { $0 != 2 }
                let first = zip(tokens, end).enumerated().first { $1.0 != $1.1 }?.offset ?? (tokens.count == end.count ? nil : min(tokens.count, end.count))
                print("PADDLE", zone.nom, source, "\(tokens.count) jetons", String(format: "%.1f s, pic %d Mo,", Date().timeIntervalSince(start), MLX.GPU.peakMemory / 1_048_576),
                      first.map { "écart au pas \($0), marge \(margins[$0])" } ?? "identique")
                XCTAssertEqual(result.output, zone.texte, "\(zone.nom), \(source)")
                // Seul écart de découpage admis : celui déjà relevé entre deux lectures Python, à un pas presque à égalité.
                if let first, first < tokens.count {
                    XCTAssertEqual(first, zone.jetons_ecart, zone.nom)
                    XCTAssertEqual(zone.jetons_ecart_candidats?.contains(tokens[first]), true, zone.nom)
                } else { XCTAssertNil(first, zone.nom) }
            }
        }
    }

    /// Un cache déjà rempli est refusé : une zone ne doit jamais hériter de la précédente.
    func testRefusesWarmCache() async throws {
        let (model, _, witnesses, folder) = try await setup()
        let made = input(try witness(witnesses.zones[5].nom, in: folder)), cache = try model.newCache(parameters: nil)
        _ = try model.prepare(made, cache: cache, state: nil, prefill: .init())
        XCTAssertThrowsError(try model.prepare(made, cache: cache, state: nil, prefill: .init())) { XCTAssertEqual($0 as? PaddleOCRVL.Failure, .warmCache) }
        // Une seule couche déjà remplie, ou aucune couche : refusé aussi.
        let mixed = try model.newCache(parameters: nil).dropLast() + [cache[0]]
        for bad in [Array(mixed), []] {
            XCTAssertThrowsError(try model.prepare(made, cache: bad, state: nil, prefill: .init())) { XCTAssertEqual($0 as? PaddleOCRVL.Failure, .warmCache) }
        }
    }
}

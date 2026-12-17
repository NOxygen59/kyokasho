// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
@testable import GLMOCRKit
import ImageIO
import MLX
@testable import OCRKit
import XCTest

/// LECTURE-DUO-001 : les deux vraies IA, enchaînées par le code de l'app. Modèles et pages sont tiers : hors du dépôt,
/// tests ignorés sans ces variables. `KYOKASHO_DUO` : dossier des modèles (`ovisocr3`, `paddleocrvl`) ;
/// `KYOKASHO_DUO_SORTIE` : où écrire ; `KYOKASHO_DUO_PDF` et `KYOKASHO_DUO_PAGES` (numéros à partir de 1) ou
/// `KYOKASHO_DUO_IMAGES` (dossier de PNG) et `KYOKASHO_DUO_NOMS`.
final class DuoReaderTests: XCTestCase {
    private static func env(_ name: String) throws -> String {
        guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else { throw XCTSkip("\(name) absent") }
        return value
    }

    private func store() throws -> ModelStore { ModelStore(root: URL(fileURLWithPath: try Self.env("KYOKASHO_DUO"))) }

    private static func image(_ url: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// Fichier de modèle tronqué ou modifié : refusé avant chargement, l'app continue.
    func testRefusesDamagedModel() async throws {
        let real = try store()
        // Même disque que les modèles : les gros fichiers sont liés, pas copiés.
        let root = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                               appropriateFor: real.url(.ovisocr3, "config.json").resolvingSymlinksInPath(), create: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for spec in ModelSpec.duoModels {
            let folder = root.appendingPathComponent(spec.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in spec.files where file.name != "tokenizer.json" {
                try FileManager.default.linkItem(at: real.url(spec, file.name).resolvingSymlinksInPath(), to: folder.appendingPathComponent(file.name))
            }
            let size = try XCTUnwrap(spec.files.first { $0.name == "tokenizer.json" }).size
            for damaged in [Data("{".utf8), Data(repeating: 0x20, count: Int(size))] {
                try damaged.write(to: folder.appendingPathComponent("tokenizer.json"))
                XCTAssertThrowsError(try DuoReader.check(spec, store: ModelStore(root: root)))
            }
            XCTAssertNoThrow(try DuoReader.check(spec, store: real))
        }
    }

    /// Un kanji rare écrit en octets garde sa place, au milieu comme à la fin ; jetons relevés sur une vraie lecture de Paddle.
    func testKeepsTrailingByteTokens() async throws {
        let store = try store()
        await PaddleOCRVL.register()
        try await GLMModel.using(directory: store.directory(.paddleocrvl), extraEOSTokens: []) { container in
            await container.perform { context in
                XCTAssertEqual(DuoReader.wholeText([4, 12, 243, 186, 192], tokenizer: context.tokenizer), "19歳")
                XCTAssertEqual(DuoReader.wholeText([243, 186, 192, 4, 12], tokenizer: context.tokenizer), "歳19")
                XCTAssertEqual(DuoReader.wholeText([], tokenizer: context.tokenizer), "")
            }
        }
    }

    /// Arrêt pendant que la vraie IA écrit : rien de gardé, aucune panne affichée, mémoire rendue, en peu de temps.
    func testStopWhileReading() async throws {
        let reader = DuoReader(store: try store()), pdf = URL(fileURLWithPath: try Self.env("KYOKASHO_DUO_PDF"))
        var saved = 0, failures = 0, released = 0
        let task = Task {
            await DeepChain.run(pages: [58, 59], effects: .init(
                first: { try await reader.first(.pdfPage(url: pdf, index: $0)) },
                second: { try await reader.second(.pdfPage(url: pdf, index: $0), $1) },
                release: { await reader.release($0); released += 1 }, load: { _ in nil }, save: { exchange, _ in saved += 1; return exchange },
                finish: { _, _ in saved += 1 }, failed: { _, _ in failures += 1 }, progress: { _, _ in }))
        }
        // Le temps de charger et de commencer à écrire : une page en demande bien plus.
        try await Task.sleep(nanoseconds: 6_000_000_000)
        let start = Date()
        task.cancel()
        await task.value
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertEqual([saved, failures], [0, 0])
        XCTAssertGreaterThan(released, 0)
        let status = await GLMOCREngine.status()
        XCTAssertNil(status.loaded)
        XCTAssertLessThan(status.gpuActiveMB, 100)
    }

    /// Une page par chaque kit, par le chemin que prennent le lecteur et l'ouverture d'un livre.
    func testKitsReadOnePage() async throws {
        let store = try store(), pdf = URL(fileURLWithPath: try Self.env("KYOKASHO_DUO_PDF")), page = Int(try Self.env("KYOKASHO_DUO_PAGE")) ?? 1
        for kit in [ReadingKit.auto, .fast] {
            let start = Date()
            let text = try await kit.read(.pdfPage(url: pdf, index: page - 1), language: .japanese, maxTokens: 4096, replacing: true, store: store)
            print("KIT \(kit) \(Int(Date().timeIntervalSince(start))) s, \(text.count) caractères")
            if let out = try? Self.env("KYOKASHO_DUO_SORTIE") { try text.write(toFile: "\(out)/\(kit).md", atomically: true, encoding: .utf8) }
            XCTAssertFalse(text.isEmpty)
        }
    }

    /// Document entier : lit, libère, relit, libère, écrit. Mesure le temps, et la mémoire rendue après chaque IA.
    func testWholeDocument() async throws {
        let reader = DuoReader(store: try store()), out = URL(fileURLWithPath: try Self.env("KYOKASHO_DUO_SORTIE"))
        XCTAssertTrue(ReadingKit.auto.isInstalled(in: try store()))
        let names: [String], input: (Int) throws -> OCRInput
        if let pdf = try? Self.env("KYOKASHO_DUO_PDF") {
            names = try Self.env("KYOKASHO_DUO_PAGES").split(separator: ",").map(String.init)
            input = { .pdfPage(url: URL(fileURLWithPath: pdf), index: Int(names[$0])! - 1) }
        } else {
            let folder = URL(fileURLWithPath: try Self.env("KYOKASHO_DUO_IMAGES"))
            names = try Self.env("KYOKASHO_DUO_NOMS").split(separator: ",").map(String.init)
            input = { .image(try Self.image(folder.appendingPathComponent(names[$0] + ".png"))) }
        }
        var failures: [String] = [], seconds: [DeepChain.Stage: Double] = [:], finished = 0, peaks: [Int] = []
        func timed<T>(_ stage: DeepChain.Stage, _ body: () async throws -> T) async rethrows -> T {
            let start = Date()
            defer { seconds[stage, default: 0] += Date().timeIntervalSince(start) }
            return try await body()
        }
        let rest = await GLMOCREngine.status().gpuActiveMB
        func file(_ page: Int, _ kind: String) -> URL { out.appendingPathComponent("\(names[page]).\(kind)") }
        await DeepChain.run(pages: Array(names.indices), effects: .init(
            first: { page in try await timed(.first) { try await reader.first(try input(page)) } },
            second: { page, exchange in try await timed(.second) { try await reader.second(try input(page), exchange) } },
            release: { stage in
                peaks.append(await GLMOCREngine.status().gpuActiveMB)
                print("DUO pointe \(stage) : \(GPU.peakMemory / 1_048_576) Mo")
                GPU.resetPeakMemory()
                await reader.release(stage)
                let status = await GLMOCREngine.status()
                XCTAssertNil(status.loaded)
                XCTAssertLessThan(status.gpuActiveMB, rest + 100, "mémoire non rendue après \(stage)")
                print("DUO libéré \(stage) : \(peaks.last!) Mo -> \(status.gpuActiveMB) Mo, cache \(status.gpuCacheMB) Mo")
            },
            load: { page in
                guard let data = try? Data(contentsOf: file(page, "json")) else { return nil }
                return try JSONDecoder().decode(DeepReading.Exchange.self, from: data)
            },
            save: { try JSONEncoder().encode($0).write(to: file($1, "json"), options: .atomic); return $0 },
            finish: { result, page in
                try result.markdown.write(to: file(page, "md"), atomically: true, encoding: .utf8)
                try JSONEncoder().encode(result.rubies.map { [$0.base, $0.reading] }).write(to: file(page, "furi"))
                finished += 1
            },
            failed: { failures.append("\(names[$0]) : \($1)") }, progress: { _, _ in }))
        print("DUO", finished, "pages, OvisOCR3", Int(seconds[.first] ?? 0), "s, Paddle", Int(seconds[.second] ?? 0), "s")
        XCTAssertEqual(failures, [])
        XCTAssertEqual(finished, names.count)
    }
}

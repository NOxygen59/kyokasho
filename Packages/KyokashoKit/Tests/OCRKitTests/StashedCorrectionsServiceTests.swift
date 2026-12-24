// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import XCTest
@testable import OCRKit

/// Corrections d'un cours remplacé : elles reviennent dès la première lecture de la page, sans attendre une relecture.
final class StashedCorrectionsServiceTests: XCTestCase {
    private struct Engine: OCREngine {
        let id: String
        var delay: UInt64 = 0
        func recognize(_ input: OCRInput) async throws -> OCRPage {
            try await Task.sleep(nanoseconds: delay)
            return StashedCorrectionsServiceTests.page(id, ["床"])
        }
    }

    private static func page(_ engine: String, _ texts: [String]) -> OCRPage {
        let box = NormBox(x: 0, y: 0, w: 1, h: 1)
        var page = OCRPage(engine: engine, lines: [], durationMs: 1)
        page.lines = texts.map {
            OCRLine(text: $0, box: box, charBoxes: CharacterLayout.proportional($0, in: box, vertical: false),
                    measuredCharBoxes: true, vertical: false, confidence: 0.9)
        }
        return page
    }

    private let url = URL(fileURLWithPath: "/dev/null")
    private var previous: CorrectionAsideStore!

    override func setUp() {
        previous = CorrectionAsideStore.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aside-service-" + UUID().uuidString)
        CorrectionAsideStore.shared = CorrectionAsideStore(root: root)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    }

    override func tearDown() { CorrectionAsideStore.shared = previous }

    private func fixture(delay: UInt64 = 0) throws -> (OCRService, String, String) {
        let database = try AppDatabase.inMemory(), id = UUID().uuidString, engine = "essai-" + UUID().uuidString
        try database.save(LibraryDocument(id: id, title: "Synthétique", originalFileName: "test.pdf", pageCount: 1, fileSize: 1))
        OCRService.register(Engine(id: engine, delay: delay))
        return (OCRService(database: database), id, engine)
    }

    private func keep(_ id: String, _ engine: String) throws {
        try CorrectionAsideStore.shared.keep(pageIndex: 0, engine: engine, entries: [KeptCorrection(original: "床", corrected: "床材")],
                                             documentId: id, sourceDocumentId: "ancien")
    }

    private func pending(_ id: String, _ engine: String) -> Int {
        CorrectionAsideStore.shared.pendingCorrections(documentId: id, pageIndex: 0, engine: engine).count
    }

    func testFirstReadGivesTheCorrectionToEveryCaller() async throws {
        let (service, id, engine) = try fixture(delay: 50_000_000)
        try keep(id, engine)
        async let first = service.page(documentId: id, url: url, pageIndex: 0, engine: engine)
        async let second = service.page(documentId: id, url: url, pageIndex: 0, engine: engine)
        let texts = try await [first, second].map { $0.lines.map(\.text) }
        XCTAssertEqual(texts, [["床材"], ["床材"]])
        let cached = await service.cached(documentId: id, pageIndex: 0, engine: engine)
        XCTAssertEqual(cached?.lines.map(\.text), ["床材"])
        XCTAssertEqual(pending(id, engine), 0)
    }

    func testPageAlreadyInCacheReceivesTheCorrection() async throws {
        let (service, id, engine) = try fixture()
        _ = try await service.page(documentId: id, url: url, pageIndex: 0, engine: engine)
        try keep(id, engine)
        for _ in 0..<2 {
            let cached = await service.cached(documentId: id, pageIndex: 0, engine: engine)
            XCTAssertEqual(cached?.lines.map(\.text), ["床材"])
        }
        XCTAssertEqual(pending(id, engine), 0)
    }

    /// Pendant une relance, lire le cache ne vide pas la réserve : la relance écraserait la page corrigée.
    func testCacheDoesNotSpendTheCorrectionDuringAForcedRead() async throws {
        let (service, id, engine) = try fixture(delay: 100_000_000)
        _ = try await service.page(documentId: id, url: url, pageIndex: 0, engine: engine)
        try keep(id, engine)
        async let forced = service.page(documentId: id, url: url, pageIndex: 0, engine: engine, force: true)
        try await Task.sleep(nanoseconds: 30_000_000)
        let during = await service.cached(documentId: id, pageIndex: 0, engine: engine)
        XCTAssertEqual(during?.lines.map(\.text), ["床"])
        let result = try await forced
        XCTAssertEqual(result.lines.map(\.text), ["床材"])
        XCTAssertEqual(pending(id, engine), 0)
    }

    /// Arrêt entre l'écriture de la page et le retrait de la réserve : la correction n'est pas reposée sur une autre ligne.
    func testReplayedCorrectionIsNotAppliedToAnotherLine() throws {
        let id = UUID().uuidString
        try keep(id, "vision")
        var page = Self.page("vision", ["床", "床"])
        page.lines[0] = page.lines[0].acceptingCorrection("床材")
        XCTAssertNil(StashedCorrections.applied(to: page, documentId: id, pageIndex: 0))
        XCTAssertEqual(pending(id, "vision"), 1)
    }

    private struct EmptyEngine: OCREngine {
        let id: String
        func recognize(_ input: OCRInput) async throws -> OCRPage { StashedCorrectionsServiceTests.page(id, []) }
    }

    /// Relecture R2 de `2c71f6a0` : le kit qui ne trouve rien n'écrase ni ne masque un texte déjà lu ou corrigé.
    func testEmptyReadIsNotStoredOverExistingText() async throws {
        let (service, id, _) = try fixture()
        let engine = "vide-" + UUID().uuidString
        OCRService.register(EmptyEngine(id: engine))
        // Page jamais lue : la page blanche est gardée, pour ne pas la relire sans fin.
        _ = try await service.page(documentId: id, url: url, pageIndex: 0, engine: engine)
        var stored = await service.cached(documentId: id, pageIndex: 0, engine: engine)
        XCTAssertNotNil(stored)

        var corrected = Self.page(OCREngineID.vision, ["床"])
        corrected.lines[0] = corrected.lines[0].acceptingCorrection("床材")
        try await service.store(corrected, documentId: id, pageIndex: 0)
        try await service.store(Self.page(engine, ["照明"]), documentId: id, pageIndex: 0)
        let read = try await service.page(documentId: id, url: url, pageIndex: 0, engine: engine, force: true)
        XCTAssertTrue(read.lines.isEmpty, "l'appelant sait que rien n'a été trouvé")
        stored = await service.cached(documentId: id, pageIndex: 0, engine: engine)
        XCTAssertEqual(stored?.lines.map(\.text), ["照明"], "lecture d'avant gardée")
        let kept = await service.retained(documentId: id, url: url, pageIndex: 0, usesPDFText: false)
        XCTAssertEqual(kept?.lines.map(\.text), ["床材"])
        // Page vide enregistrée par une version précédente : la recherche trouve encore le texte des autres lectures.
        try await service.store(Self.page(OCREngineID.ndlocr, []), documentId: id, pageIndex: 0)
        XCTAssertEqual(service.search("床材", documentId: id, engines: [OCREngineID.ndlocr, OCREngineID.vision]).count, 1)
    }

    /// Constat 6 (vague 139) : une correction faite sur le texte du PDF se trouve ; le texte d'origine reste à PDFKit.
    func testSearchFindsACorrectionOfThePDFTextOnly() async throws {
        let (service, id, _) = try fixture()
        let engines = [OCREngineID.vision, OCREngineID.pdfText]
        var page = Self.page(OCREngineID.pdfText, ["床", "照明"])
        try await service.store(page, documentId: id, pageIndex: 0)
        XCTAssertEqual(service.search("照明", documentId: id, engines: engines).count, 0)
        page.lines[0] = page.lines[0].acceptingCorrection("床材")
        try await service.store(page, documentId: id, pageIndex: 0)
        XCTAssertEqual(service.search("床材", documentId: id, engines: engines).map(\.page), [0])
    }

    /// Kit simulé, présent seulement pendant son essai.
    private struct Kit: OCREngine {
        nonisolated(unsafe) static var texts: [String]?
        let id = OCREngineID.ndlocr
        var isAvailable: Bool { Self.texts != nil }
        func recognize(_ input: OCRInput) async throws -> OCRPage { StashedCorrectionsServiceTests.page(id, Self.texts ?? []) }
    }

    /// Relecture R2 de `fc20f427` : « Lire tout le document », l'export et la recherche suivent la lecture affichée.
    func testExportAndSearchFollowTheDisplayedReading() async throws {
        let database = try AppDatabase.inMemory(), id = UUID().uuidString, order = [OCREngineID.ndlocr, OCREngineID.vision]
        try database.save(LibraryDocument(id: id, title: "Synthétique", originalFileName: "test.pdf", pageCount: 2, fileSize: 1))
        let service = OCRService(database: database)
        OCRService.register(Kit())
        defer { Kit.texts = nil }
        func exported(_ page: Int) throws -> [String]? {
            try ExportReads.annotations(database, documentId: id, pages: 0...1, includingOCR: true).ocr[page]?.lines.map(\.text)
        }
        // Le kit ne trouve rien : le texte d'Apple Vision reste la lecture de départ.
        Kit.texts = []
        try await service.store(Self.page(OCREngineID.vision, ["空間"]), documentId: id, pageIndex: 1)
        let fallback = try await service.startingPage(documentId: id, url: url, pageIndex: 1, usesPDFText: false)
        XCTAssertEqual(fallback.lines.map(\.text), ["空間"])
        // Page corrigée : pas relue.
        Kit.texts = ["照明"]
        var corrected = Self.page(OCREngineID.vision, ["床"])
        corrected.lines[0] = corrected.lines[0].acceptingCorrection("床材")
        try await service.store(corrected, documentId: id, pageIndex: 0)
        _ = try await service.startingPage(documentId: id, url: url, pageIndex: 0, usesPDFText: false)
        XCTAssertEqual(try database.ocrEngines(documentId: id, pageIndex: 0), [OCREngineID.vision])
        // Lecture brute ajoutée à côté (analyse, ancienne version) : la correction garde sa place partout.
        try await service.store(Self.page(OCREngineID.ndlocr, ["照明"]), documentId: id, pageIndex: 0)
        XCTAssertEqual(try exported(0), ["床材"])
        XCTAssertEqual(service.search("床材", documentId: id, engines: order).count, 1)
        XCTAssertEqual(service.search("照明", documentId: id, engines: order).count, 0)
        // « Relire et effacer mes corrections » : la lecture du kit passe devant partout.
        let generation = await service.generation(documentId: id)
        _ = try await service.page(documentId: id, url: url, pageIndex: 0, engine: OCREngineID.ndlocr, force: true)
        try await service.releaseCorrections(documentId: id, pageIndex: 0, keeping: OCREngineID.ndlocr, expectedGeneration: generation)
        XCTAssertEqual(try exported(0), ["照明"])
        XCTAssertEqual(service.search("照明", documentId: id, engines: order).count, 1)
        // Correction d'un ancien format, invisible à l'écran : la lecture plus récente du kit passe devant.
        var old = Self.page(OCREngineID.vision, ["旧文"])
        old.lines[0] = old.lines[0].acceptingCorrection("旧文")
        old.version = OCRPage.unrotatedMinimumVersion - 1
        try await service.store(old, documentId: id, pageIndex: 1, createdAt: Date(timeIntervalSinceNow: -60))
        try await service.store(Self.page(OCREngineID.ndlocr, ["照明"]), documentId: id, pageIndex: 1)
        XCTAssertEqual(try exported(1), ["照明"])
    }
}

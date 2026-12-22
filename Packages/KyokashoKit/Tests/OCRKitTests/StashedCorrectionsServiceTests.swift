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
}

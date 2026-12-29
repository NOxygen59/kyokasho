// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import XCTest
import ReaderCore
@testable import OCRKit

final class OCRCorrectionNotificationTests: XCTestCase {
    func testSuccessfulStoreNotifiesAfterPersistenceWithExactScope() async throws {
        let db = try AppDatabase.inMemory()
        let id = UUID().uuidString
        try db.save(LibraryDocument(id: id, title: "Synthétique", originalFileName: "test.pdf", pageCount: 2, fileSize: 1))
        let service = OCRService(database: db)
        let page = OCRPage(engine: OCREngineID.vision, lines: [], durationMs: 0)
        let updated = expectation(description: "lecteur averti après écriture")
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("kyokasho.ocrCacheUpdated"), object: nil, queue: nil) { note in
            guard note.userInfo?["documentId"] as? String == id else { return }
            XCTAssertEqual(note.userInfo?["pageIndex"] as? Int, 1)
            XCTAssertEqual(note.userInfo?["engine"] as? String, page.engine)
            XCTAssertEqual(try? db.ocrEngines(documentId: id, pageIndex: 1), [page.engine])
            updated.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        try await service.store(page, documentId: id, pageIndex: 1)
        await fulfillment(of: [updated], timeout: 1)
    }

    /// « Relire avec le kit » sur une page corrigée (PLAN-KITS-OCR-001) : la correction laisse la première place, son texte reste.
    func testReleasedCorrectionsStopWinningButKeepTheirText() async throws {
        let db = try AppDatabase.inMemory()
        let id = UUID().uuidString
        try db.save(LibraryDocument(id: id, title: "Synthétique", originalFileName: "test.pdf", pageCount: 2, fileSize: 1))
        let service = OCRService(database: db)
        func page(_ engine: String, _ text: String, edited: Bool) -> OCRPage {
            var line = OCRLine(text: text, box: NormBox(x: 0, y: 0, w: 1, h: 0.1), charBoxes: [], measuredCharBoxes: false, vertical: false, confidence: 1)
            line.edited = edited ? true : nil
            return OCRPage(engine: engine, lines: [line], durationMs: 0)
        }
        for index in [0, 1] {
            try await service.store(page(OCREngineID.vision, "照明", edited: true), documentId: id, pageIndex: index)
            try await service.store(page(OCREngineID.ndlocr, "空間", edited: true), documentId: id, pageIndex: index)
        }
        let generation = await service.generation(documentId: id)
        try await service.releaseCorrections(documentId: id, pageIndex: 0, keeping: OCREngineID.ndlocr, expectedGeneration: generation)
        let released = await service.cached(documentId: id, pageIndex: 0, engine: OCREngineID.vision)
        XCTAssertEqual(released?.text, "照明")
        XCTAssertEqual(released?.hasManualEdits, false)
        let kept = await service.cached(documentId: id, pageIndex: 0, engine: OCREngineID.ndlocr)
        XCTAssertEqual(kept?.hasManualEdits, true, "le moteur relu n'est pas touché")
        let other = await service.cached(documentId: id, pageIndex: 1, engine: OCREngineID.vision)
        XCTAssertEqual(other?.hasManualEdits, true, "les autres pages non plus")
        // Pages ajoutées ou retirées pendant la lecture : l'index peut désigner une autre page.
        do {
            try await service.releaseCorrections(documentId: id, pageIndex: 1, keeping: OCREngineID.ndlocr, expectedGeneration: generation &+ 1)
            XCTFail("aurait dû refuser")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    /// Relecture R2 de `24dbced1` : « Analyser » puis « Accepter les corrections » partait d'une lecture du kit ajoutée à côté, qui
    /// passait ensuite devant la page corrigée à la main. L'analyse part de la page corrigée.
    func testAnalysisStartsFromTheCorrectedReading() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 { ctx.beginPDFPage(nil); ctx.fill(CGRect(x: 10, y: 10, width: 50, height: 50)); ctx.endPDFPage() }
        ctx.closePDF()
        let db = try AppDatabase.inMemory()
        let id = UUID().uuidString
        try db.save(LibraryDocument(id: id, title: "Synthétique", originalFileName: "test.pdf", pageCount: 3, fileSize: 1))
        let service = OCRService(database: db)
        func page(_ engine: String, _ text: String?, edited: Bool = false) -> OCRPage {
            let lines = text.map { text -> [OCRLine] in
                var line = OCRLine(text: text, box: NormBox(x: 0, y: 0, w: 1, h: 0.1), charBoxes: [], measuredCharBoxes: false, vertical: false, confidence: 1)
                line.edited = edited ? true : nil
                return [line]
            }
            return OCRPage(engine: engine, lines: lines ?? [], durationMs: 0)
        }
        // Page corrigée sous Vision, avec une lecture du kit à côté.
        try await service.store(page(OCREngineID.vision, "retouche", edited: true), documentId: id, pageIndex: 0)
        try await service.store(page(OCREngineID.ndlocr, "kit"), documentId: id, pageIndex: 0)
        let start = try await service.startingPage(documentId: id, url: url, pageIndex: 0, usesPDFText: true)
        XCTAssertEqual(start.text, "retouche")
        // Livre lu seulement par GLM-OCR : retrouvé, pas sauté.
        try await service.store(page(OCREngineID.glmocr, "glm"), documentId: id, pageIndex: 1)
        let glm = try await service.startingPage(documentId: id, url: url, pageIndex: 1, usesPDFText: true)
        XCTAssertEqual(glm.text, "glm")
        // Kit qui ne trouve rien : le texte déjà lu reste retenu.
        try await service.store(page(OCREngineID.vision, "vision"), documentId: id, pageIndex: 2)
        try await service.store(page(OCREngineID.ndlocr, nil), documentId: id, pageIndex: 2)
        let kept = await service.retained(documentId: id, url: url, pageIndex: 2, usesPDFText: true)
        XCTAssertEqual(kept?.text, "vision")
    }

    func testAcceptedLineSurvivesReopeningAndReproofreadingWithResidualDoubts() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("synthetic.sqlite")
        let id = UUID().uuidString
        var accepted = OCRLine(text: "末来", box: NormBox(x: 0, y: 0, w: 1, h: 0.1), charBoxes: [],
                               measuredCharBoxes: false, vertical: false, confidence: 0.2)
        accepted.doubt = [0, 1]
        // Même opération que les choix de l'analyse, y compris conserver le texte sans le modifier.
        accepted = accepted.acceptingCorrection(accepted.text)
        XCTAssertEqual(accepted.edited, true)
        XCTAssertEqual(accepted.doubt, [])
        var residual = accepted
        residual.edited = nil
        residual.doubt = [0]
        let page = OCRPage(engine: OCREngineID.vision, lines: [accepted, residual], durationMs: 0)
        do {
            let db = try AppDatabase.open(at: url)
            try db.save(LibraryDocument(id: id, title: "Synthétique", originalFileName: "test.pdf", pageCount: 1, fileSize: 1))
            try await OCRService(database: db).store(page, documentId: id, pageIndex: 0)
        }
        let reopened = OCRService(database: try AppDatabase.open(at: url))
        let read = await reopened.cached(documentId: id, pageIndex: 0, engine: page.engine)
        let cached = try XCTUnwrap(read)
        XCTAssertEqual(cached, page)
        let refined = await OCRProofreader.proofread(cached) { text in [(text.count, false)] }
        let compared = OCRReferenceDiff.markDifferences(refined, reference: "未来未来")
        XCTAssertEqual(compared.lines[0], accepted)
        XCTAssertEqual(OCRProofreader.doubtful(compared), [1], "seule la ligne non acceptée reste à revoir")
        XCTAssertFalse(OCRReferenceDiff.suggestions(compared, reference: "未来未来").contains { $0.line == 0 })
        let other = await reopened.cached(documentId: UUID().uuidString, pageIndex: 0, engine: page.engine)
        XCTAssertNil(other, "aucune correction propagée à un autre document")
    }

    func testChangedCorrectionUpdatesGeometryAndProtectsChosenText() {
        let box = NormBox(x: 0, y: 0, w: 1, h: 0.1)
        var original = OCRLine(text: "未来", box: box, charBoxes: CharacterLayout.proportional("未来", in: box, vertical: false),
                               measuredCharBoxes: true, vertical: false, confidence: 0.3)
        original.doubt = [0]
        let sameLength = original.acceptingCorrection("末来")
        XCTAssertEqual(sameLength.charBoxes, original.charBoxes)
        XCTAssertTrue(sameLength.measuredCharBoxes)
        let longer = original.acceptingCorrection("未来の土地")
        XCTAssertEqual(longer.charBoxes.count, longer.text.count)
        XCTAssertFalse(longer.measuredCharBoxes)
        XCTAssertEqual(longer.edited, true)
        XCTAssertEqual(longer.doubt, [])
    }

    func testFailedStoreDoesNotNotify() async throws {
        let service = OCRService(database: try AppDatabase.inMemory())
        let missing = UUID().uuidString
        let updated = expectation(description: "aucun faux succès")
        updated.isInverted = true
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("kyokasho.ocrCacheUpdated"), object: nil, queue: nil) { note in
            if note.userInfo?["documentId"] as? String == missing { updated.fulfill() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        do {
            try await service.store(OCRPage(engine: "test", lines: [], durationMs: 0), documentId: missing, pageIndex: 0)
            XCTFail("document inexistant : l'écriture doit échouer")
        } catch {}
        await fulfillment(of: [updated], timeout: 0.1)
    }

    func testCorrectionCanBeRevertedWithoutRereading() {
        let box = NormBox(x: 0, y: 0, w: 1, h: 1)
        let original = OCRLine(text: "相对湿度", box: box, charBoxes: Array(repeating: box, count: 4),
                               measuredCharBoxes: true, vertical: false, confidence: 0.9)
        let corrected = original.acceptingCorrection("相対湿度計")
        XCTAssertEqual(corrected.originalText, "相对湿度")
        XCTAssertFalse(corrected.measuredCharBoxes)
        // Une deuxième correction garde le texte de l'OCR, pas la première correction.
        XCTAssertEqual(corrected.acceptingCorrection("相対湿度").originalText, "相对湿度")
        let reverted = corrected.revertingCorrection
        // Texte d'origine rendu ; ses quatre boîtes identiques ne sont pas des mesures (contre-revue 5a0f68f, P2 1).
        XCTAssertEqual(reverted, original.downgradingDuplicateBoxes())
        XCTAssertEqual(reverted.text, original.text)
        XCTAssertFalse(reverted.measuredCharBoxes)
        // « Garder tel quel » n'est pas une correction : rien à annuler.
        XCTAssertNil(original.acceptingCorrection("相对湿度").originalText)
    }
}

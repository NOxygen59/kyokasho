// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GRDB
@testable import OCRKit
import PencilKit
import ReaderCore
import XCTest

/// PLAN-DIAG-001 E3 tranche 6 (inventaire `E3-T6-INVENTAIRE-EXPORT.md`, AV-DIAG-007) : lectures de l'export sur une vraie
/// base jetable et de vrais fichiers — même repli, événement complet sur une vraie erreur, silence sinon (passage prouvé) ;
/// lecture de la base des annotations qui échoue → export arrêté (classe c).
final class ExportDiagnosedReadsTests: XCTestCase {
    let docId = "doc-secret-export"
    var db: AppDatabase!
    var folder: URL!
    var events: [DiagnosticEvent] = []
    var report: ExportReads.Report { { [unowned self] in self.events.append($0) } }

    func freshDatabase() throws {
        db = try AppDatabase.inMemory()
        try db.save(LibraryDocument(id: docId, title: "Titre secret", originalFileName: "livre-secret.pdf", pageCount: 5, fileSize: 1))
        events = []
    }

    override func setUpWithError() throws {
        try freshDatabase()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-export-diag-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        events = []
    }

    override func tearDown() {
        if let folder {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                chmod(folder.appendingPathComponent(name).path, 0o644)
            }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - Aides

    func execute(_ sql: String) throws { try db.writer.write { try $0.execute(sql: sql) } }

    /// Erreur réellement levée par l'appel direct : l'attendu se construit depuis son domaine et son code.
    func measured(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch {
            return .from(error)
        }
        XCTFail("l'appel direct devait échouer")
        return .aucune
    }

    func assertFallback(_ event: DiagnosticEvent?, _ step: String, cause: DiagnosticCause, withRef: Bool = true,
                        file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, .export, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertEqual(event.ref, withRef ? DiagnosticCenter.shared.ref(docId) : nil, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
        let text = DiagnosticLine.event(event, at: Date(timeIntervalSince1970: 0))
        for leak in [docId, "secret", "Titre", "/"] { XCTAssertFalse(text.contains(leak), text, file: file, line: line) }
    }

    /// `edited` : ligne corrigée à la main (comme une correction de l'utilisateur enregistrée).
    func ocrJSON(_ text: String, edited: Bool = false) throws -> Data {
        let box = NormBox(x: 0.1, y: 0.1, w: 0.2, h: 0.05)
        var line = OCRLine(text: text, box: box, charBoxes: [], measuredCharBoxes: false, vertical: false, confidence: 1)
        if edited { line.edited = true }
        return try JSONEncoder().encode(OCRPage(engine: "e", lines: [line], durationMs: 1))
    }

    /// Données témoins : pages 0 à 2 annotées, page 4 hors de la plage demandée (1...2 sauf mention).
    func seed() throws {
        for page in [1, 4] {
            try db.save(Highlight(documentId: docId, pageIndex: page, rects: [], color: .yellow, text: "surligné \(page)"))
            try db.save(PageComment(documentId: docId, pageIndex: page, body: "note \(page)"))
        }
        try db.save(InkDrawing(documentId: docId, pageIndex: 2, data: PKDrawing().dataRepresentation() + Data([1])), isEmpty: false)
        let old = Date(timeIntervalSince1970: 100), new = Date(timeIntervalSince1970: 200)
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 1, engine: "ancien", json: try ocrJSON("ancien"), durationMs: 1, createdAt: old))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 1, engine: "récent", json: try ocrJSON("récent", edited: true), durationMs: 1,
                                    createdAt: new))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 2, engine: "vide",
                                    json: try JSONEncoder().encode(OCRPage(engine: "vide", lines: [], durationMs: 1)), durationMs: 1))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 4, engine: "hors", json: try ocrJSON("hors"), durationMs: 1))
    }

    /// Sources réelles qui comptent leurs appels.
    final class Counter { var highlights = 0, comments = 0, ink = 0, ocr = 0, decode = 0 }
    func counting(_ c: Counter) -> ExportReads.AnnotationSources {
        var s = ExportReads.AnnotationSources()
        s.highlights = { c.highlights += 1; return try $0.highlights(documentId: $1) }
        s.comments = { c.comments += 1; return try $0.comments(documentId: $1) }
        s.ink = { c.ink += 1; return try $0.inkDrawing(documentId: $1, pageIndex: $2) }
        s.ocr = { c.ocr += 1; return try $0.ocrResults(documentId: $1) }
        s.decode = { c.decode += 1; return try JSONDecoder().decode(OCRPage.self, from: $0) }
        return s
    }

    // MARK: - Sites 1 à 5 (annotations)

    func testAnnotationsNominalReadIsUnchanged() throws {
        try seed()
        let c = Counter()
        let a = try ExportReads.annotations(db, documentId: docId, pages: 1...2, sources: counting(c), filter: DiagnosticOnceFilter(),
                                            report: report)
        XCTAssertEqual(a.highlights.map(\.text), ["surligné 1"], "page hors plage filtrée")
        XCTAssertEqual(a.comments.map(\.body), ["note 1"])
        XCTAssertEqual(Array(a.ink.keys), [2], "page 1 sans dessin : nil normal")
        XCTAssertEqual(a.ink[2], try db.inkDrawing(documentId: docId, pageIndex: 2)?.data, "données d'encre telles quelles")
        XCTAssertNotNil(a.ink[2])
        XCTAssertEqual(a.ocr.keys.sorted(), [1], "page 2 : OCR sans ligne ignoré ; page 4 hors plage")
        XCTAssertEqual(a.ocr[1]?.lines.map(\.text), ["récent"], "le plus récent l'emporte")
        XCTAssertEqual(a.ocr[1]?.hasManualEdits, true, "correction à la main conservée")
        XCTAssertEqual([c.highlights, c.comments, c.ink, c.ocr, c.decode], [1, 1, 2, 1, 3])
        XCTAssertTrue(events.isEmpty)
    }

    /// Images et PDF annoté : aucun OCR lu ni décodé, le reste à l'identique.
    func testOCRIsNotReadWhenTheFormatDoesNotWriteIt() throws {
        try seed()
        let c = Counter()
        let a = try ExportReads.annotations(db, documentId: docId, pages: 1...2, includingOCR: false, sources: counting(c),
                                            filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(a.highlights.map(\.text), ["surligné 1"])
        XCTAssertEqual(a.comments.map(\.body), ["note 1"])
        XCTAssertEqual(Array(a.ink.keys), [2])
        XCTAssertTrue(a.ocr.isEmpty)
        XCTAssertEqual([c.highlights, c.comments, c.ink, c.ocr, c.decode], [1, 1, 2, 0, 0])
        XCTAssertTrue(events.isEmpty)
    }

    func testEachDatabaseFailureStopsTheExportWithOneEvent() throws {
        let cases: [(table: String, step: String, read: (AppDatabase) throws -> Any?, before: [Int])] = [
            ("highlight", "export_surlignages_lecture", { try $0.highlights(documentId: "doc-secret-export") }, [1, 0, 0, 0]),
            ("pageComment", "export_notes_lecture", { try $0.comments(documentId: "doc-secret-export") }, [1, 1, 0, 0]),
            ("ocrResult", "export_ocr_lecture", { try $0.ocrResults(documentId: "doc-secret-export") }, [1, 1, 2, 1]),
        ]
        for item in cases {
            try freshDatabase()
            try seed()
            try execute("ALTER TABLE \(item.table) RENAME TO \(item.table)_cache")
            let expected = try measured { try item.read(self.db) }
            let filter = DiagnosticOnceFilter()
            for attempt in 1...2 {
                let c = Counter()
                XCTAssertThrowsError(try ExportReads.annotations(db, documentId: docId, pages: 1...2, sources: counting(c), filter: filter,
                                                                 report: report)) {
                    XCTAssertEqual($0 as? ExportReads.AnnotationsUnreadable, ExportReads.AnnotationsUnreadable(), item.table)
                }
                XCTAssertEqual([c.highlights, c.comments, c.ink, c.ocr], item.before, "\(item.table) : rien lu après l'échec")
                XCTAssertEqual(c.decode, 0, item.table)
                XCTAssertEqual(events.count, attempt, "\(item.table) : non plafonné, une émission par export demandé")
            }
            for event in events { assertFallback(event, item.step, cause: expected) }
        }
    }

    /// Encre : retirer la table `inkDrawing` ne fait pas lever la lecture, GRDB s'arrête net (`fetchOne(key:)` exige une
    /// clé unique). La panne est donc une vraie erreur SQLite de la même base (table absente), levée par la source
    /// d'encre à la deuxième page, après une vraie lecture de la première.
    func testInkDatabaseFailureStopsTheExportWithOneEvent() throws {
        try seed()
        try db.save(InkDrawing(documentId: docId, pageIndex: 1, data: PKDrawing().dataRepresentation() + Data([2])), isEmpty: false)
        XCTAssertNotNil(try db.inkDrawing(documentId: docId, pageIndex: 1), "la première page lue porte de l'encre")
        let failing: (AppDatabase) throws -> InkDrawing? = { db in
            try db.writer.read { try $0.execute(sql: "SELECT * FROM inkDrawing_absente") }
            return nil
        }
        let expected = try measured { try failing(self.db) }
        let filter = DiagnosticOnceFilter()
        for attempt in 1...2 {
            let c = Counter()
            var s = counting(c)
            var visited: [Int] = []
            s.ink = { db, id, page in
                c.ink += 1
                visited.append(page)
                return page == 1 ? try db.inkDrawing(documentId: id, pageIndex: page) : try failing(db)
            }
            XCTAssertThrowsError(try ExportReads.annotations(db, documentId: docId, pages: 1...3, sources: s, filter: filter, report: report)) {
                XCTAssertEqual($0 as? ExportReads.AnnotationsUnreadable, ExportReads.AnnotationsUnreadable())
            }
            XCTAssertEqual(visited, [1, 2], "page 1 lue (avec encre), arrêt exactement à la page 2, jamais la page 3")
            XCTAssertEqual([c.highlights, c.comments, c.ink, c.ocr, c.decode], [1, 1, 2, 0, 0], "ni OCR ni décodage après l'échec")
            XCTAssertEqual(events.count, attempt, "non plafonné")
        }
        for event in events { assertFallback(event, "export_encre_lecture", cause: expected) }
    }

    func testUndecodableOCRIsSkippedAndCapped() throws {
        try seed()
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 1, engine: "abîmé", json: Data("pas du json".utf8), durationMs: 1,
                                    createdAt: Date(timeIntervalSince1970: 300)))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 1, engine: "vide-récent",
                                    json: try JSONEncoder().encode(OCRPage(engine: "v", lines: [], durationMs: 1)), durationMs: 1,
                                    createdAt: Date(timeIntervalSince1970: 400)))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 2, engine: "après", json: try ocrJSON("page deux"), durationMs: 1,
                                    createdAt: Date(timeIntervalSince1970: 500)))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 4, engine: "abîmé-hors", json: Data("{".utf8), durationMs: 1))
        let expected = try measured { try JSONDecoder().decode(OCRPage.self, from: Data("pas du json".utf8)) }
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 {
            let c = Counter()
            let a = try ExportReads.annotations(db, documentId: docId, pages: 1...2, sources: counting(c), filter: filter, report: report)
            XCTAssertEqual(a.ocr[1]?.lines.map(\.text), ["récent"], "abîmé puis vide plus récents : le précédent valide reste")
            XCTAssertEqual(a.ocr[2]?.lines.map(\.text), ["page deux"], "page suivante atteinte malgré l'erreur")
            XCTAssertEqual(c.decode, 6, "décodage refait à chaque export ; l'abîmé hors plage n'est jamais décodé")
        }
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "export_ocr_illisible", cause: expected)
        _ = try ExportReads.annotations(db, documentId: docId, pages: 1...2, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(events.count, 2, "filtre vierge : réémet")
    }

    func testCancellationInDatabaseReadIsRethrownWithoutEvent() throws {
        try seed()
        var s = ExportReads.AnnotationSources()
        s.highlights = { _, _ in throw CancellationError() }
        XCTAssertThrowsError(try ExportReads.annotations(db, documentId: docId, pages: 1...2, sources: s, filter: DiagnosticOnceFilter(),
                                                         report: report)) { XCTAssertTrue($0 is CancellationError, "pas de message d'annotations") }
        XCTAssertTrue(events.isEmpty)
    }

    func testCancellationInDecodeIsSilent() throws {
        try seed()
        var s = ExportReads.AnnotationSources()
        var calls = 0
        s.decode = { _ in calls += 1; throw CancellationError() }
        let a = try ExportReads.annotations(db, documentId: docId, pages: 1...2, sources: s, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(a.ocr.isEmpty)
        XCTAssertEqual(calls, 3)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Site 6 (dessin)

    func testDrawingDecodeFailureIsCapped() throws {
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40)].enumerated().map {
            PKStrokePoint(location: $0.element, timeOffset: Double($0.offset), size: CGSize(width: 4, height: 4), opacity: 1, force: 1,
                          azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let drawn = try XCTUnwrap(ExportReads.drawing(PKDrawing(strokes: [stroke]).dataRepresentation(), documentId: docId,
                                                      filter: DiagnosticOnceFilter(), report: report))
        XCTAssertEqual(drawn.strokes.count, 1, "vrai dessin relu")
        let empty = try XCTUnwrap(ExportReads.drawing(PKDrawing().dataRepresentation(), documentId: docId, filter: DiagnosticOnceFilter(),
                                                      report: report))
        XCTAssertTrue(empty.strokes.isEmpty, "dessin vide valide : silencieux, non rendu par l'appelant")
        XCTAssertTrue(events.isEmpty)
        let bad = Data("pas un dessin".utf8)
        let expected = try measured { try PKDrawing(data: bad) }
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 { XCTAssertNil(ExportReads.drawing(bad, documentId: docId, filter: filter, report: report)) }
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "export_encre_illisible", cause: expected)
    }

    // MARK: - Site 7 (référence d'égalisation)

    func testEqualizationReference() throws {
        var reads = 0
        let counting: (AppDatabase, String) throws -> Double? = { reads += 1; return try $0.equalizationReference(documentId: $1) }
        let filter = DiagnosticOnceFilter()
        XCTAssertNil(ExportReads.equalizationReference(db, documentId: docId, filter: filter, report: report, read: counting), "absente")
        try db.fixEqualizationReference(812.5, documentId: docId)
        XCTAssertEqual(ExportReads.equalizationReference(db, documentId: docId, filter: filter, report: report, read: counting), 812.5)
        XCTAssertTrue(events.isEmpty)
        try execute("ALTER TABLE equalizationReference RENAME TO equalizationReference_cache")
        let expected = try measured { try self.db.equalizationReference(documentId: self.docId) }
        for _ in 0..<2 { XCTAssertNil(ExportReads.equalizationReference(db, documentId: docId, filter: filter, report: report, read: counting)) }
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "export_reference_egalisation", cause: expected)
    }

    // MARK: - Sites 8 à 10 (textes IA et traductions)

    func testTextEachStepMissingIsSilentAndRealFailuresAreCapped() throws {
        let good = folder.appendingPathComponent("ia.md"), missing = folder.appendingPathComponent("absent.md")
        let blank = folder.appendingPathComponent("vide.md")
        let locked = folder.appendingPathComponent("verrou.md"), latin = folder.appendingPathComponent("latin.md")
        try Data("テキスト".utf8).write(to: good)
        try Data().write(to: blank)
        try Data("x".utf8).write(to: locked)
        chmod(locked.path, 0o000)
        try Data([0xFF, 0xFE, 0xFD]).write(to: latin)
        let lockedCause = try measured { try String(contentsOf: locked, encoding: .utf8) }
        let latinCause = try measured { try String(contentsOf: latin, encoding: .utf8) }
        XCTAssertNotEqual(lockedCause, latinCause)
        let steps: [StaticString] = ["export_lecture_ia_illisible", "export_traduction_fr_illisible", "export_traduction_en_illisible"]
        let filter = DiagnosticOnceFilter()
        for step in steps {
            var reads = 0
            let counting: (URL) throws -> String = { reads += 1; return try String(contentsOf: $0, encoding: .utf8) }
            func read(_ url: URL) -> String? {
                ExportReads.text(url, step: step, documentId: docId, filter: filter, report: report, read: counting)
            }
            let before = events.count
            XCTAssertEqual(read(good), "テキスト", "\(step)")
            XCTAssertEqual(read(blank), "", "\(step) : fichier vide, l'appelant passe au repli")
            XCTAssertNil(read(missing), "\(step) : absent, page pas encore lue")
            XCTAssertEqual(events.count, before, "\(step) : nominal, vide et absent silencieux")
            for _ in 0..<2 { XCTAssertNil(read(locked)); XCTAssertNil(read(latin)) }
            XCTAssertEqual(reads, 7, "\(step) : chaque lecture faite")
            XCTAssertEqual(events.count, before + 2, "\(step) : une émission par cause")
            assertFallback(events[before], "\(step)", cause: lockedCause)
            assertFallback(events[before + 1], "\(step)", cause: latinCause)
        }
        XCTAssertEqual(events.count, 6, "étapes indépendantes : même cause, étape distincte, nouvelle émission")
    }

    // MARK: - Site 11 (rotations)

    func testPageTransforms() throws {
        var emptyReads = 0
        XCTAssertEqual(ExportReads.pageTransforms(db, documentId: docId, filter: DiagnosticOnceFilter(), report: report,
                                                  read: { emptyReads += 1; return try $0.pageTransforms(documentId: $1) }), [:],
                       "table présente sans ligne : dictionnaire vide normal")
        XCTAssertEqual(emptyReads, 1)
        XCTAssertTrue(events.isEmpty)
        try db.save(PageTransform(documentId: docId, pageIndex: 3, rotation: 90))
        XCTAssertEqual(ExportReads.pageTransforms(db, documentId: docId, filter: DiagnosticOnceFilter(), report: report).mapValues(\.rotation),
                       [3: 90])
        XCTAssertTrue(events.isEmpty)
        try execute("ALTER TABLE pageTransform RENAME TO pageTransform_cache")
        let expected = try measured { try self.db.pageTransforms(documentId: self.docId) }
        var reads = 0
        let counting: (AppDatabase, String) throws -> [Int: PageTransform] = { reads += 1; return try $0.pageTransforms(documentId: $1) }
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 {
            XCTAssertEqual(ExportReads.pageTransforms(db, documentId: docId, filter: filter, report: report, read: counting).count, 0)
        }
        XCTAssertEqual(reads, 2, "lecture refaite à chaque export")
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "export_rotations_lecture", cause: expected)
        _ = ExportReads.pageTransforms(db, documentId: docId, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(events.count, 2, "filtre vierge : réémet")
    }

    // MARK: - Annulation aux autres frontières

    func testCancellationAtOtherBoundariesIsSilent() throws {
        var calls = 0
        let filter = DiagnosticOnceFilter()
        XCTAssertNil(ExportReads.equalizationReference(db, documentId: docId, filter: filter, report: report,
                                                       read: { _, _ in calls += 1; throw CancellationError() }))
        XCTAssertNil(ExportReads.text(folder.appendingPathComponent("x.md"), step: "export_lecture_ia_illisible", documentId: docId,
                                      filter: filter, report: report, read: { _ in calls += 1; throw CancellationError() }))
        XCTAssertEqual(ExportReads.pageTransforms(db, documentId: docId, filter: filter, report: report,
                                                  read: { _, _ in calls += 1; throw CancellationError() }), [:])
        XCTAssertEqual(calls, 3, "chaque lecture faite, même repli")
        XCTAssertTrue(events.isEmpty, "annulation : jamais un repli")
        XCTAssertEqual(filter.saturated, 0)
        XCTAssertTrue(filter.admit("export_reference_egalisation", .annulee), "filtre vierge : rien n'a été admis pour l'annulation")
    }
}

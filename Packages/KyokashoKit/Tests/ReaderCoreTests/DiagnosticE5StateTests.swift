// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GRDB
import OCRKit
import ReaderCore
import ReviewKit
import XCTest

final class DiagnosticE5StateTests: XCTestCase {
    func testCountsOnlyAggregatesAndDistinguishesZeroFromUnknown() throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let database = try AppDatabase.open(at: f.root.appendingPathComponent("app.sqlite"))
        let review = try ReviewStore.open(directory: f.root.appendingPathComponent("review"))
        XCTAssertEqual(database.diagnosticLibraryCounts(persistent: true).documents, 0)
        XCTAssertEqual(database.diagnosticLibraryCounts(persistent: true).notes, 0)
        XCTAssertEqual(review.diagnosticCardCount(persistent: true), 0)

        let ids = ["SENTINELLE_LIVRE", "SENTINELLE_CORBEILLE"]
        let trash = DocumentTrash(entries: [ids[1]: Date()])
        XCTAssertTrue(trash.contains(ids[1])) // Comme dans l'app : marquée ailleurs, la ligne reste en SQLite.
        for id in ids {
            try database.save(.init(id: id, title: "SENTINELLE_TITRE", originalFileName: "SENTINELLE_FICHIER.pdf", pageCount: 1, fileSize: 1))
        }
        try database.save(PageComment(documentId: ids[1], pageIndex: 0, body: "SENTINELLE_NOTE"))
        let deck = try XCTUnwrap(review.decks().first?.id)
        let template = try XCTUnwrap(review.templates().first?.id)
        var card = StudyCard(deckId: deck, templateId: template, key: "SENTINELLE_CARTE", fields: ["Mot": "SENTINELLE_CHAMP"])
        card.suspended = true
        XCTAssertTrue(try review.add(card).suspended)
        let library = database.diagnosticLibraryCounts(persistent: true)
        XCTAssertEqual(library.documents, 2)
        XCTAssertEqual(library.notes, 1)
        XCTAssertEqual(review.diagnosticCardCount(persistent: true), 1)
        XCTAssertNil(database.diagnosticLibraryCounts(persistent: false).documents)
        XCTAssertNil(database.diagnosticLibraryCounts(persistent: false).notes)
        XCTAssertNil(review.diagnosticCardCount(persistent: false))

        let models = DiagnosticExportState.ModelCounts(official: [("SENTINELLE_MODELE", .ocr, true),
            ("SENTINELLE_MODELE", .chat, true), ("SENTINELLE_PANNE", .layout, nil)],
            importedIDs: ["SENTINELLE_MODELE", "SENTINELLE_IMPORT", "SENTINELLE_IMPORT"])
        XCTAssertEqual(models[.ocr], 1)
        XCTAssertEqual(models[.chat], 0)
        XCTAssertEqual(models[.imported], 1)
        XCTAssertNil(models[.layout])
        let state = DiagnosticExportState(version: "9.1.0", build: "12", documents: library.documents, notes: library.notes,
                                          cards: review.diagnosticCardCount(persistent: true), freeBytes: nil, models: models)
        let bytes = try f.payload(state).bytes
        XCTAssertNil(bytes.range(of: Data("SENTINELLE".utf8)))
        let text = String(decoding: bytes, as: UTF8.self)
        for line in ["version=9.1.0", "build=12", "documents_total_corbeille_incluse=2", "notes_total=1",
                     "cartes_total_suspendues_incluses=1", "octets_libres=inconnu", "modeles_ocr_officiel=1",
                     "modeles_chat_officiel=0", "modeles_mise_en_page=inconnu", "modeles_importes=1"] {
            XCTAssertTrue(text.contains("\n\(line)\n"), line)
        }
        // Une vraie erreur SQL rend seulement le compteur concerné inconnu. Les bases utilisées sont jetables.
        try database.writer.write { try $0.execute(sql: "DROP TABLE pageComment") }
        try review.writer.write { try $0.execute(sql: "DROP TABLE card") }
        XCTAssertEqual(database.diagnosticLibraryCounts(persistent: true).documents, 2)
        XCTAssertNil(database.diagnosticLibraryCounts(persistent: true).notes)
        XCTAssertNil(review.diagnosticCardCount(persistent: true))
    }

    func testInstalledInventoryIgnoresStagingAndMarksUnreadableImportUnknown() throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let fm = FileManager.default
        let root = f.root.appendingPathComponent("inventaire", isDirectory: true)
        let store = ModelStore(root: root)
        let new = store.diagnosticModelCounts()
        for category in DiagnosticExportState.ModelCategory.allCases { XCTAssertEqual(new[category], 0, "\(category)") }
        for spec in [ModelSpec.ndlocr, .qwen35chat4b, .ppdoclayout, .degan] {
            try fm.createDirectory(at: store.directory(spec), withIntermediateDirectories: true)
            for file in spec.files { try f.put("POIDS_SYNTHETIQUES", at: store.url(spec, file.name)) }
        }
        let staging = root.appendingPathComponent(".staging-fixture", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        try f.put("SENTINELLE_INCOMPLETE", at: staging.appendingPathComponent("local.json"))
        let recognized = store.diagnosticModelCounts()
        for category in [DiagnosticExportState.ModelCategory.ocr, .chat, .layout, .enhancement] {
            XCTAssertEqual(recognized[category], 1, "\(category)")
        }
        XCTAssertEqual(recognized[.imported], 0)
        let unreadable = root.appendingPathComponent("local-fixture", isDirectory: true)
        try fm.createDirectory(at: unreadable, withIntermediateDirectories: false)
        try f.put("PAS_DU_JSON", at: unreadable.appendingPathComponent("local.json"))
        XCTAssertNil(store.diagnosticModelCounts()[.imported])
        try fm.removeItem(at: unreadable)

        // Revue R2 Codex E5B, B1 : fiche valide comptée ; fiche hors plafond, fiche ou dossier en lien → inconnu,
        // le reste de l'état restant connu.
        let valid = #"{"id":"local-fixture","name":"Synthétique","modelType":"qwen3_5","size":1,"importedAt":"2026-12-10T00:00:00Z"}"#
        try fm.createDirectory(at: unreadable, withIntermediateDirectories: false)
        try f.put(valid, at: unreadable.appendingPathComponent("local.json"))
        XCTAssertEqual(store.diagnosticModelCounts()[.imported], 1)

        let oversize = root.appendingPathComponent("local-geante", isDirectory: true)
        try fm.createDirectory(at: oversize, withIntermediateDirectories: false)
        // JSON valide rembourré : sans plafond il serait décodé et compté.
        let padded = valid.replacingOccurrences(of: "local-fixture", with: "local-geante")
            + String(repeating: " ", count: ModelStore.diagnosticInfoByteLimit)
        try f.put(padded, at: oversize.appendingPathComponent("local.json"))
        let big = store.diagnosticModelCounts()
        XCTAssertNil(big[.imported])
        XCTAssertEqual(big[.ocr], 1)
        try fm.removeItem(at: oversize)

        let linkedFile = root.appendingPathComponent("local-lien", isDirectory: true)
        try fm.createDirectory(at: linkedFile, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: linkedFile.appendingPathComponent("local.json"),
                                  withDestinationURL: unreadable.appendingPathComponent("local.json"))
        XCTAssertNil(store.diagnosticModelCounts()[.imported])
        try fm.removeItem(at: linkedFile)

        let linkedFolder = root.appendingPathComponent("local-dossier-lien")
        try fm.createSymbolicLink(at: linkedFolder, withDestinationURL: unreadable)
        XCTAssertNil(store.diagnosticModelCounts()[.imported])
        try fm.removeItem(at: linkedFolder)
        XCTAssertEqual(store.diagnosticModelCounts()[.imported], 1)

        // Passage 3 : fiche valide hors de `Models`, référencée par un lien physique → inconnu ; témoin ordinaire compté.
        let outside = f.root.appendingPathComponent("fiche-exterieure.json")
        try f.put(valid.replacingOccurrences(of: "local-fixture", with: "local-physique"), at: outside)
        let hard = root.appendingPathComponent("local-physique", isDirectory: true)
        try fm.createDirectory(at: hard, withIntermediateDirectories: false)
        try fm.linkItem(at: outside, to: hard.appendingPathComponent("local.json"))
        XCTAssertNil(store.diagnosticModelCounts()[.imported])
        try fm.removeItem(at: hard)
        XCTAssertEqual(store.diagnosticModelCounts()[.imported], 1)

        // Passage 2 : `Models` lui-même en lien vers un dossier ordinaire et valide → inconnu, jamais lu ; et de bout
        // en bout, le fichier partagé garde ses sections et dit `modeles_importes=inconnu`.
        let linkedRoot = f.root.appendingPathComponent("inventaire-lien")
        try fm.createSymbolicLink(at: linkedRoot, withDestinationURL: root)
        let throughLink = ModelStore(root: linkedRoot).diagnosticModelCounts()
        XCTAssertNil(throughLink[.imported])
        let export = try E5ExportFixture(); defer { export.clean() }
        let state = DiagnosticExportState(version: "9.1.0", build: "12", documents: 1, notes: 2, cards: 3,
                                          freeBytes: 4096, models: throughLink)
        let text = String(decoding: try export.payload(state).bytes, as: UTF8.self)
        for expected in ["KYOKASHO-DIAGNOSTIC 1", "modeles_importes=inconnu", "documents_total_corbeille_incluse=1",
                         "[journal_actuel]", "[journal_precedent]", "[batterie]"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
    }
}

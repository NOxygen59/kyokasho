// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GRDB
@testable import ReaderCore
import XCTest

/// PLAN-DIAG-001 E3 tranche 7 (inventaire `E3-T7-INVENTAIRE-APPMODEL.md`, AV-DIAG-008) : opérations du cœur de l'app sur
/// une vraie base jetable et de vrais fichiers — même repli, événement complet sur une vraie erreur, silence sinon
/// (passage prouvé) ; réglages illisibles signalés (`failed`) pour le message de lancement.
final class AppModelOperationsTests: XCTestCase {
    let docId = "doc-secret-app"
    var db: AppDatabase!
    var folder: URL!
    var events: [DiagnosticEvent] = []
    var report: AppModelOperations.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-appmodel-diag-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        events = []
    }

    override func tearDown() {
        if let folder {
            for name in (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [] {
                chmod(folder.appendingPathComponent(name).path, 0o755)
            }
            chmod(folder.path, 0o755)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - Aides

    func execute(_ sql: String) throws { try db.writer.write { try $0.execute(sql: sql) } }

    func raw(_ json: String, key: String) throws {
        try execute("INSERT OR REPLACE INTO setting (key, value) VALUES ('\(key)', '\(json)')")
    }

    /// Erreur réellement levée par l'appel direct : l'attendu se construit depuis son domaine et son code.
    func measured(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch {
            let ns = error as NSError
            return .systeme(domain: ns.domain, code: ns.code)
        }
        XCTFail("l'appel direct devait échouer")
        return .aucune
    }

    func assertFallback(_ event: DiagnosticEvent?, _ step: String, zone: DiagnosticZone, cause: DiagnosticCause, ref: String? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, zone, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertEqual(event.ref, ref.map { DiagnosticCenter.shared.ref($0) }, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
        let text = DiagnosticLine.event(event, at: Date(timeIntervalSince1970: 0))
        for leak in [docId, "secret", "kyokasho-appmodel", "/"] { XCTAssertFalse(text.contains(leak), text, file: file, line: line) }
    }

    // MARK: - Site 2 (dossier Bench)

    func testBenchFolderCreatedOrExistingIsSilentAndBlockedEmits() throws {
        let bench = folder.appendingPathComponent("a/Bench", isDirectory: true)
        var calls = 0
        let counting: (URL) throws -> Void = { calls += 1; try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
        AppModelOperations.createFolder(bench, report: report, create: counting)
        AppModelOperations.createFolder(bench, report: report, create: counting)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: bench.path, isDirectory: &isDir) && isDir.boolValue)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(events.isEmpty, "créé puis déjà présent : silence")
        let locked = folder.appendingPathComponent("verrou", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        chmod(locked.path, 0o555)
        let target = locked.appendingPathComponent("Bench", isDirectory: true)
        let expected = try measured { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) }
        AppModelOperations.createFolder(target, report: report, create: counting)
        XCTAssertEqual(calls, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "app_dossier_bench", zone: .app, cause: expected)
    }

    // MARK: - Sites 3 et 4 (réglages, classe c)

    func testSettingsAbsentAreDefaultSilentAndStoredAreRead() throws {
        var reads = 0
        let a = AppModelOperations.appSettings(db, report: report, read: {
            reads += 1; return try $0.storedValueStrictly(AppSettings.self, forKey: AppDatabase.appSettingsKey)
        })
        let r = AppModelOperations.readerDefaults(db, report: report, read: {
            reads += 1; return try $0.storedValueStrictly(ReaderSettings.self, forKey: AppDatabase.readerDefaultsKey)
        })
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(a.value, AppSettings()); XCTAssertFalse(a.failed)
        XCTAssertEqual(r.value, .default); XCTAssertFalse(r.failed)
        var settings = AppSettings()
        settings.ocrAutoCurrentPage = !settings.ocrAutoCurrentPage
        try db.setAppSettings(settings)
        var reader = ReaderSettings.default
        reader.autoCrop = !reader.autoCrop
        try db.setReaderDefaults(reader)
        let a2 = AppModelOperations.appSettings(db, report: report), r2 = AppModelOperations.readerDefaults(db, report: report)
        XCTAssertEqual(a2.value, settings, "valeur distincte du défaut relue"); XCTAssertFalse(a2.failed)
        XCTAssertEqual(r2.value, reader); XCTAssertFalse(r2.failed)
        XCTAssertEqual(a2.value, try db.appSettings(), "même résultat que la lecture partagée")
        XCTAssertEqual(r2.value, try db.readerDefaults())
        XCTAssertTrue(events.isEmpty)
    }

    func testInvalidJSONGivesDefaultFailedAndEvent() throws {
        try raw("pas du json", key: AppDatabase.appSettingsKey)
        try raw("[1, 2]", key: AppDatabase.readerDefaultsKey)
        XCTAssertEqual(try db.appSettings(), AppSettings(), "la lecture partagée reste tolérante (inchangée)")
        let appCause = try measured { try JSONDecoder().decode(AppSettings.self, from: Data("pas du json".utf8)) }
        let readerCause = try measured { try JSONDecoder().decode(ReaderSettings.self, from: Data("[1, 2]".utf8)) }
        for _ in 0..<2 {
            let a = AppModelOperations.appSettings(db, report: report), r = AppModelOperations.readerDefaults(db, report: report)
            XCTAssertEqual(a.value, AppSettings()); XCTAssertTrue(a.failed)
            XCTAssertEqual(r.value, .default); XCTAssertTrue(r.failed)
        }
        XCTAssertEqual(events.count, 4, "non plafonné : lu une fois par lancement")
        assertFallback(events[0], "reglages_app_illisibles", zone: .app, cause: appCause)
        assertFallback(events[1], "reglages_lecteur_illisibles", zone: .app, cause: readerCause)
    }

    func testSQLFailureGivesDefaultFailedAndEvent() throws {
        try execute("ALTER TABLE setting RENAME TO setting_cache")
        let expected = try measured { try self.db.storedValueStrictly(AppSettings.self, forKey: AppDatabase.appSettingsKey) }
        let a = AppModelOperations.appSettings(db, report: report), r = AppModelOperations.readerDefaults(db, report: report)
        XCTAssertTrue(a.failed); XCTAssertTrue(r.failed)
        XCTAssertEqual(a.value, AppSettings()); XCTAssertEqual(r.value, .default)
        XCTAssertEqual(events.count, 2)
        assertFallback(events[0], "reglages_app_illisibles", zone: .app, cause: expected)
        assertFallback(events[1], "reglages_lecteur_illisibles", zone: .app, cause: expected)
    }

    func testSettingsCancellationIsSilentButKeepsDefault() {
        let a = AppModelOperations.appSettings(db, report: report, read: { _ in throw CancellationError() })
        XCTAssertEqual(a.value, AppSettings())
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Site 5 (dossiers)

    func testFoldersNominalAndFailure() throws {
        let created = try db.createFolder(name: "Dossier témoin", space: "etude")
        XCTAssertEqual(AppModelOperations.folders(db, report: report).folders.map(\.id), [created.id])
        XCTAssertTrue(events.isEmpty)
        try execute("ALTER TABLE folder RENAME TO folder_cache")
        let expected = try measured { try self.db.libraryFolders() }
        var reads = 0
        XCTAssertTrue(AppModelOperations.folders(db, report: report, read: { reads += 1; return try $0.libraryFolders() }).folders.isEmpty)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "bibliotheque_dossiers_lecture", zone: .bibliotheque, cause: expected)
    }

    // MARK: - Site 6 (copie importée)

    func testImportedCopyRemovedMissingSilentLockedCapped() throws {
        let copy = folder.appendingPathComponent("copie.pdf")
        try Data("pdf".utf8).write(to: copy)
        var calls = 0
        let counting: (URL) throws -> Void = { calls += 1; try FileManager.default.removeItem(at: $0) }
        let filter = DiagnosticOnceFilter()
        AppModelOperations.removeImportedCopy(copy, filter: filter, report: report, remove: counting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "copie effacée au nominal")
        AppModelOperations.removeImportedCopy(copy, filter: filter, report: report, remove: counting)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(events.isEmpty, "absente : silence")
        let box = folder.appendingPathComponent("boite", isDirectory: true)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let kept = box.appendingPathComponent("copie.pdf")
        try Data("pdf".utf8).write(to: kept)
        chmod(box.path, 0o555)
        let expected = try measured { try FileManager.default.removeItem(at: kept) }
        for _ in 0..<2 { AppModelOperations.removeImportedCopy(kept, filter: filter, report: report, remove: counting) }
        XCTAssertEqual(calls, 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path), "copie laissée comme avant")
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "import_copie_non_effacee", zone: .importation, cause: expected)
        AppModelOperations.removeImportedCopy(kept, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(events.count, 2, "filtre vierge : réémet")
    }

    // MARK: - Sites 7 et 10 (relecture des documents)

    func testDocumentsNominalAndFailureKeepCurrentList() throws {
        let stored = LibraryDocument(id: docId, title: "Titre secret", originalFileName: "livre-secret.pdf", pageCount: 3, fileSize: 1)
        try db.save(stored)
        let current = [LibraryDocument(id: "en-memoire", title: "Mémoire", originalFileName: "m.pdf", pageCount: 1, fileSize: 1)]
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            XCTAssertEqual(AppModelOperations.documents(db, step: step, current: current, report: report).map(\.id), [docId])
        }
        XCTAssertTrue(events.isEmpty)
        try execute("ALTER TABLE document RENAME TO document_cache")
        let expected = try measured { try self.db.allDocuments() }
        var reads = 0
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            let list = AppModelOperations.documents(db, step: step, current: current, report: report,
                                                    read: { reads += 1; return try $0.allDocuments() })
            XCTAssertEqual(list.map(\.id), ["en-memoire"], "liste en mémoire gardée")
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 2)
        assertFallback(events[0], "corbeille_restauration_relecture", zone: .bibliotheque, cause: expected)
        assertFallback(events[1], "suppression_echec_relecture", zone: .bibliotheque, cause: expected)
    }

    // MARK: - Site 8 (numéros imprimés)

    func testPrintedNumbersFailureIsCapped() throws {
        XCTAssertEqual(AppModelOperations.printedNumbers(db, filter: DiagnosticOnceFilter(), report: report).count, 0)
        XCTAssertTrue(events.isEmpty, "table vide : silence")
        try execute("ALTER TABLE pageIdentity RENAME TO pageIdentity_cache")
        let expected = try measured { try self.db.printedNumbers() }
        var reads = 0
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 {
            XCTAssertTrue(AppModelOperations.printedNumbers(db, filter: filter, report: report,
                                                            read: { reads += 1; return try $0.printedNumbers() }).isEmpty)
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "pages_numeros_imprimes_lecture", zone: .pages, cause: expected)
    }

    // MARK: - Site 9 (brouillons)

    func testDraftsRemovedMissingSilentLockedEmitsWithRef() throws {
        let store = NoteDraftStore(folder: folder.appendingPathComponent("Brouillons", isDirectory: true))
        try store.write([1: "brouillon"], documentId: docId)
        var calls = 0
        let counting: (String) throws -> Void = { calls += 1; try store.removeAll(documentId: $0) }
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: counting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(documentId: docId).path))
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: counting)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(events.isEmpty, "effacé puis absent : silence")
        try store.write([2: "autre"], documentId: docId)
        chmod(store.folder.path, 0o555)
        let expected = try measured { try FileManager.default.removeItem(at: store.url(documentId: self.docId)) }
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: counting)
        XCTAssertEqual(calls, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(documentId: docId).path), "brouillons laissés comme avant")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "suppression_brouillons_non_effaces", zone: .bibliotheque, cause: expected, ref: docId)
    }
}

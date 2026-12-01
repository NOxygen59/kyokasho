// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@_spi(Testing) import DiagnosticKit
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
            return .systeme(domain: .test(ns.domain), code: ns.code)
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
        for leak in [docId, "TitreSentinelle", "NomSentinelle", "kyokasho-appmodel", "DescriptionSentinelle", "/private", "/var"] {
            XCTAssertFalse(text.contains(leak), text, file: file, line: line)
        }
        XCTAssertTrue(text.contains("[erreur] [\(zone.rawValue)] étape=\(step) issue=repli"), text, file: file, line: line)
        XCTAssertEqual(text.contains("doc="), ref != nil, "doc= seulement avec une référence", file: file, line: line)
    }

    /// Octets stockés de chaque valeur (`CAST(value AS BLOB)`), par clé : comparaison binaire, pas de chaînes Swift.
    func storedBytes() throws -> [String: Data] {
        try db.writer.read { db in
            Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: "SELECT key, CAST(value AS BLOB) AS bytes FROM setting")
                .map { ($0["key"] as String, $0["bytes"] as Data) })
        }
    }

    /// Erreur injectée portant des sentinelles (description, chemin) : jamais rendues dans la ligne.
    let sentinel = NSError(domain: NSCocoaErrorDomain, code: 513,
                           userInfo: [NSLocalizedDescriptionKey: "DescriptionSentinelle « TitreSentinelle »",
                                      NSFilePathErrorKey: "/private/var/NomSentinelle.pdf",
                                      NSLocalizedFailureReasonErrorKey: "TitreSentinelle"])

    func assertNoSettingValues(in events: [DiagnosticEvent], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(events.isEmpty, file: file, line: line)
        for event in events {
            let text = DiagnosticLine.event(event, at: Date(timeIntervalSince1970: 0))
            for leak in ["pas du json", "[1, 2]", "app.settings", "reader.defaults", "autoCrop", "ocrAutoCurrentPage"] {
                XCTAssertFalse(text.contains(leak), text, file: file, line: line)
            }
        }
    }

    // MARK: - Site 2 (dossier Bench)

    func testBenchFolderCreatedOrExistingIsSilentAndBlockedEmits() throws {
        let bench = folder.appendingPathComponent("a/Bench", isDirectory: true)
        var calls = 0
        let counting: (URL) throws -> Void = { calls += 1; try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
        AppModelOperations.createFolder(bench, report: report, create: counting)
        try Data("garde".utf8).write(to: bench.appendingPathComponent("témoin.txt"))
        AppModelOperations.createFolder(bench, report: report, create: counting)
        XCTAssertEqual(try Data(contentsOf: bench.appendingPathComponent("témoin.txt")), Data("garde".utf8), "contenu conservé")
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: bench.path, isDirectory: &isDir) && isDir.boolValue)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(events.isEmpty, "créé puis déjà présent : silence")
        // Vrai refus : un fichier ordinaire occupe la place d'un parent.
        let blocker = folder.appendingPathComponent("parent")
        try Data("fichier".utf8).write(to: blocker)
        let target = blocker.appendingPathComponent("Bench", isDirectory: true)
        let expected = try measured { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) }
        AppModelOperations.createFolder(target, report: report, create: counting)
        XCTAssertEqual(calls, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(try Data(contentsOf: blocker), Data("fichier".utf8), "fichier bloquant intact")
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
        XCTAssertEqual(try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM setting") }, 0, "aucune ligne créée")
        var settings = AppSettings()
        settings.ocrAutoCurrentPage = !settings.ocrAutoCurrentPage
        try db.setAppSettings(settings)
        var reader = ReaderSettings.default
        reader.autoCrop = !reader.autoCrop
        try db.setReaderDefaults(reader)
        let before = try storedBytes()
        let a2 = AppModelOperations.appSettings(db, report: report), r2 = AppModelOperations.readerDefaults(db, report: report)
        XCTAssertEqual(a2.value, settings, "valeur distincte du défaut relue"); XCTAssertFalse(a2.failed)
        XCTAssertEqual(r2.value, reader); XCTAssertFalse(r2.failed)
        XCTAssertEqual(a2.value, try db.appSettings(), "même résultat que la lecture partagée")
        XCTAssertEqual(r2.value, try db.readerDefaults())
        XCTAssertEqual(try storedBytes(), before, "aucune réécriture après lecture complète")
        // Ancien JSON valide mais incomplet, chacun avec un champ distinctif : lu comme avant (décodeurs tolérants), sans réécriture.
        try raw("{\"autoCrop\": true}", key: AppDatabase.readerDefaultsKey)
        try raw("{\"ocrAutoCurrentPage\": true}", key: AppDatabase.appSettingsKey)
        let partial = try storedBytes()
        let r3 = AppModelOperations.readerDefaults(db, report: report), a3 = AppModelOperations.appSettings(db, report: report)
        XCTAssertFalse(r3.failed); XCTAssertFalse(a3.failed)
        XCTAssertEqual(r3.value, try db.readerDefaults()); XCTAssertTrue(r3.value.autoCrop)
        XCTAssertEqual(a3.value, try db.appSettings()); XCTAssertTrue(a3.value.ocrAutoCurrentPage)
        XCTAssertEqual(try storedBytes(), partial, "aucune réécriture après lecture partielle")
        XCTAssertTrue(events.isEmpty)
    }

    func testEachInvalidJSONAloneOtherStillReadSilently() throws {
        var reader = ReaderSettings.default
        reader.autoCrop = !reader.autoCrop
        var settings = AppSettings()
        settings.ocrAutoCurrentPage = !settings.ocrAutoCurrentPage
        // App illisible, lecteur valide distinctif.
        try db.setReaderDefaults(reader)
        try raw("pas du json", key: AppDatabase.appSettingsKey)
        XCTAssertEqual(try db.appSettings(), AppSettings(), "la lecture partagée reste tolérante (inchangée)")
        let appCause = try measured { try JSONDecoder().decode(AppSettings.self, from: Data("pas du json".utf8)) }
        var before = try storedBytes()
        for _ in 0..<2 {
            let a = AppModelOperations.appSettings(db, report: report), r = AppModelOperations.readerDefaults(db, report: report)
            XCTAssertEqual(a.value, AppSettings()); XCTAssertTrue(a.failed)
            XCTAssertEqual(r.value, reader); XCTAssertFalse(r.failed, "l'autre réglage reste lu")
        }
        XCTAssertEqual(try storedBytes(), before, "valeurs laissées telles quelles")
        XCTAssertEqual(events.count, 2, "non plafonné : lu une fois par lancement")
        for event in events { assertFallback(event, "reglages_app_illisibles", zone: .app, cause: appCause) }
        assertNoSettingValues(in: events)
        // Lecteur illisible, app valide distinctive.
        events = []
        try db.setAppSettings(settings)
        try raw("[1, 2]", key: AppDatabase.readerDefaultsKey)
        let readerCause = try measured { try JSONDecoder().decode(ReaderSettings.self, from: Data("[1, 2]".utf8)) }
        before = try storedBytes()
        for _ in 0..<2 {
            let a = AppModelOperations.appSettings(db, report: report), r = AppModelOperations.readerDefaults(db, report: report)
            XCTAssertEqual(a.value, settings); XCTAssertFalse(a.failed, "l'autre réglage reste lu")
            XCTAssertEqual(r.value, .default); XCTAssertTrue(r.failed)
        }
        XCTAssertEqual(try storedBytes(), before)
        XCTAssertEqual(events.count, 2)
        for event in events { assertFallback(event, "reglages_lecteur_illisibles", zone: .app, cause: readerCause) }
        assertNoSettingValues(in: events)
    }

    func testSQLFailureGivesDefaultFailedAndEvent() throws {
        try execute("ALTER TABLE setting RENAME TO setting_cache")
        let appCause = try measured { try self.db.storedValueStrictly(AppSettings.self, forKey: AppDatabase.appSettingsKey) }
        let readerCause = try measured { try self.db.storedValueStrictly(ReaderSettings.self, forKey: AppDatabase.readerDefaultsKey) }
        let a = AppModelOperations.appSettings(db, report: report), r = AppModelOperations.readerDefaults(db, report: report)
        XCTAssertTrue(a.failed); XCTAssertTrue(r.failed)
        XCTAssertEqual(a.value, AppSettings()); XCTAssertEqual(r.value, .default)
        XCTAssertEqual(events.count, 2)
        assertFallback(events[0], "reglages_app_illisibles", zone: .app, cause: appCause)
        assertFallback(events[1], "reglages_lecteur_illisibles", zone: .app, cause: readerCause)
    }

    func testSettingsCancellationIsSilentDefaultAndNotFailed() {
        var calls = 0
        let a = AppModelOperations.appSettings(db, report: report, read: { _ in calls += 1; throw CancellationError() })
        let r = AppModelOperations.readerDefaults(db, report: report, read: { _ in calls += 1; throw CancellationError() })
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(a.value, AppSettings()); XCTAssertFalse(a.failed, "annulation : pas de message")
        XCTAssertEqual(r.value, .default); XCTAssertFalse(r.failed)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Site 5 (dossiers)

    func testFoldersNominalAndFailure() throws {
        var silentReads = 0
        XCTAssertEqual(AppModelOperations.folders(db, report: report, read: { silentReads += 1; return try $0.libraryFolders() }),
                       LibraryFolders(), "base vide")
        XCTAssertEqual(silentReads, 1)
        try db.save(LibraryDocument(id: docId, title: "TitreSentinelle", originalFileName: "NomSentinelle.pdf", pageCount: 3, fileSize: 1))
        _ = try db.createFolder(name: "Zèbre", space: LibrarySpace.study.rawValue)
        let created = try db.createFolder(name: "Abeille", space: LibrarySpace.study.rawValue, moving: [docId])
        let read = AppModelOperations.folders(db, report: report, read: { silentReads += 1; return try $0.libraryFolders() })
        XCTAssertEqual(silentReads, 2, "lecture réelle faite aussi sur la base peuplée")
        XCTAssertEqual(read, try db.libraryFolders(), "dossiers ordonnés et appartenance identiques à la lecture directe")
        XCTAssertEqual(read.folders.map(\.name), ["Abeille", "Zèbre"])
        XCTAssertEqual(read.membership, [docId: created.id])
        XCTAssertTrue(events.isEmpty)
        try execute("ALTER TABLE folder RENAME TO folder_cache")
        let expected = try measured { try self.db.libraryFolders() }
        var reads = 0
        XCTAssertEqual(AppModelOperations.folders(db, report: report, read: { reads += 1; return try $0.libraryFolders() }), LibraryFolders(),
                       "repli complet : ni dossier ni appartenance")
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
        XCTAssertEqual(try Data(contentsOf: kept), Data("pdf".utf8), "copie laissée comme avant, octet pour octet")
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "import_copie_non_effacee", zone: .importation, cause: expected)
        AppModelOperations.removeImportedCopy(kept, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(events.count, 2, "filtre vierge : réémet")
        assertFallback(events[1], "import_copie_non_effacee", zone: .importation, cause: expected)
    }

    // MARK: - Sites 7 et 10 (relecture des documents)

    func testDocumentsNominalAndFailureKeepCurrentList() throws {
        let current = [LibraryDocument(id: "en-memoire", title: "Mémoire", originalFileName: "m.pdf", pageCount: 1, fileSize: 1)]
        var silentReads = 0
        let countingRead: (AppDatabase) throws -> [LibraryDocument] = { silentReads += 1; return try $0.allDocuments() }
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            XCTAssertEqual(AppModelOperations.documents(db, step: step, current: current, report: report, read: countingRead), [],
                           "vide lu : pas de repli")
        }
        try db.save(LibraryDocument(id: "ancien", title: "Ancien", originalFileName: "a.pdf", pageCount: 1, fileSize: 1,
                                    importedAt: Date(timeIntervalSince1970: 100)))
        try db.save(LibraryDocument(id: docId, title: "TitreSentinelle", originalFileName: "NomSentinelle.pdf", pageCount: 3, fileSize: 1,
                                    importedAt: Date(timeIntervalSince1970: 200)))
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            XCTAssertEqual(AppModelOperations.documents(db, step: step, current: current, report: report, read: countingRead),
                           try db.allDocuments(), "liste complète et ordre identiques à la lecture directe")
        }
        XCTAssertEqual(silentReads, 4)
        XCTAssertEqual(try db.allDocuments().map(\.id), [docId, "ancien"])
        XCTAssertTrue(events.isEmpty)
        try execute("ALTER TABLE document RENAME TO document_cache")
        let expected = try measured { try self.db.allDocuments() }
        var reads = 0
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            let list = AppModelOperations.documents(db, step: step, current: current, report: report,
                                                    read: { reads += 1; return try $0.allDocuments() })
            XCTAssertEqual(list, current, "liste en mémoire gardée telle quelle")
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 2)
        assertFallback(events[0], "corbeille_restauration_relecture", zone: .bibliotheque, cause: expected)
        assertFallback(events[1], "suppression_echec_relecture", zone: .bibliotheque, cause: expected)
    }

    // MARK: - Site 8 (numéros imprimés)

    func testPrintedNumbersFailureIsCapped() throws {
        var silentReads = 0
        let countingRead: (AppDatabase) throws -> [String: [Int?]] = { silentReads += 1; return try $0.printedNumbers() }
        XCTAssertEqual(AppModelOperations.printedNumbers(db, filter: DiagnosticOnceFilter(), report: report, read: countingRead).count, 0)
        XCTAssertTrue(events.isEmpty, "table vide : silence")
        try db.save(LibraryDocument(id: docId, title: "TitreSentinelle", originalFileName: "NomSentinelle.pdf", pageCount: 3, fileSize: 1))
        for (position, number) in [(1, "NULL"), (0, "12"), (2, "14")] {
            try execute("INSERT INTO pageIdentity (documentId, position, pageId, printedNumber) VALUES ('\(docId)', \(position), 'p\(position)', \(number))")
        }
        XCTAssertEqual(AppModelOperations.printedNumbers(db, filter: DiagnosticOnceFilter(), report: report, read: countingRead),
                       [docId: [12, nil, 14]])
        XCTAssertEqual(silentReads, 2)
        XCTAssertEqual(try db.printedNumbers(), [docId: [12, nil, 14]])
        XCTAssertTrue(events.isEmpty)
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
        try store.write([1: "voisin"], documentId: "voisin")
        var calls = 0
        let counting: (String) throws -> Void = { calls += 1; try store.removeAll(documentId: $0) }
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: counting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(documentId: docId).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(documentId: "voisin").path), "brouillon voisin préservé")
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: counting)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(events.isEmpty, "effacé puis absent : silence")
        try store.write([2: "autre"], documentId: docId)
        let bytes = try Data(contentsOf: store.url(documentId: docId))
        chmod(store.folder.path, 0o555)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(documentId: docId).path), "fichier visible au prétest")
        let expected = try measured { try store.removeAll(documentId: self.docId) }
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: counting)
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(try Data(contentsOf: store.url(documentId: docId)), bytes, "brouillons laissés comme avant, octet pour octet")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "suppression_brouillons_non_effaces", zone: .bibliotheque, cause: expected, ref: docId)
    }

    /// Fichier disparu entre le prétest de `removeAll` et son retrait : l'« introuvable » de premier niveau, injecté à la
    /// frontière du retrait (la course réelle n'est pas reproduite), reste silencieux ; une permission ne l'est pas.
    func testDraftsVanishedAfterPretestIsSilentPermissionIsNot() {
        var calls = 0
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: { _ in
            calls += 1; throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)
        })
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(events.isEmpty)
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: { _ in calls += 1; throw self.sentinel })
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(events.count, 1, "permission : vraie panne")
        assertFallback(events.first, "suppression_brouillons_non_effaces", zone: .bibliotheque,
                       cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513), ref: docId)
    }

    // MARK: - Annulation, plafond partagé, sentinelles

    func testCancellationEverywhereIsSilentSameFallbackAndLeavesFilterUnused() throws {
        let filter = DiagnosticOnceFilter(capacity: 2)
        var calls = 0
        let current = [LibraryDocument(id: "en-memoire", title: "Mémoire", originalFileName: "m.pdf", pageCount: 1, fileSize: 1)]
        AppModelOperations.createFolder(folder, report: report, create: { _ in calls += 1; throw CancellationError() })
        XCTAssertEqual(AppModelOperations.folders(db, report: report, read: { _ in calls += 1; throw CancellationError() }), LibraryFolders())
        AppModelOperations.removeImportedCopy(folder, filter: filter, report: report, remove: { _ in calls += 1; throw CancellationError() })
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            XCTAssertEqual(AppModelOperations.documents(db, step: step, current: current, report: report,
                                                        read: { _ in calls += 1; throw CancellationError() }), current)
        }
        XCTAssertEqual(AppModelOperations.printedNumbers(db, filter: filter, report: report,
                                                         read: { _ in calls += 1; throw CancellationError() }), [:])
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: { _ in calls += 1; throw CancellationError() })
        XCTAssertEqual(calls, 7, "chaque opération tentée")
        XCTAssertTrue(events.isEmpty, "annulation : jamais un repli")
        // Le filtre (capacité 2) n'a rien consommé : deux vraies pannes suivantes sont encore admises.
        AppModelOperations.removeImportedCopy(folder, filter: filter, report: report, remove: { _ in throw self.sentinel })
        XCTAssertEqual(AppModelOperations.printedNumbers(db, filter: filter, report: report, read: { _ in throw self.sentinel }), [:])
        XCTAssertEqual(events.count, 2)
        let cause = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 513)
        assertFallback(events[0], "import_copie_non_effacee", zone: .importation, cause: cause)
        assertFallback(events[1], "pages_numeros_imprimes_lecture", zone: .pages, cause: cause)
        XCTAssertEqual(filter.saturated, 0)
    }

    func testSharedFilterKeysByStepAndCause() throws {
        let filter = DiagnosticOnceFilter()
        let other = NSError(domain: NSCocoaErrorDomain, code: 640)
        for _ in 0..<2 {
            AppModelOperations.removeImportedCopy(folder, filter: filter, report: report, remove: { _ in throw self.sentinel })
            XCTAssertEqual(AppModelOperations.printedNumbers(db, filter: filter, report: report, read: { _ in throw self.sentinel }), [:])
        }
        AppModelOperations.removeImportedCopy(folder, filter: filter, report: report, remove: { _ in throw other })
        XCTAssertEqual(events.count, 3, "même étape et même cause : une fois ; autre étape ou autre cause : nouvelle clé")
        let cause = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 513)
        assertFallback(events[0], "import_copie_non_effacee", zone: .importation, cause: cause)
        assertFallback(events[1], "pages_numeros_imprimes_lecture", zone: .pages, cause: cause)
        assertFallback(events[2], "import_copie_non_effacee", zone: .importation, cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 640))
        XCTAssertTrue(DiagnosticLine.event(events[0], at: Date(timeIntervalSince1970: 0)).contains("[erreur] [import]"))
    }

    func testSentinelErrorNeverRenderedOnEveryPath() {
        let current: [LibraryDocument] = []
        AppModelOperations.createFolder(folder, report: report, create: { _ in throw self.sentinel })
        _ = AppModelOperations.appSettings(db, report: report, read: { _ in throw self.sentinel })
        _ = AppModelOperations.readerDefaults(db, report: report, read: { _ in throw self.sentinel })
        _ = AppModelOperations.folders(db, report: report, read: { _ in throw self.sentinel })
        AppModelOperations.removeImportedCopy(folder, filter: DiagnosticOnceFilter(), report: report, remove: { _ in throw self.sentinel })
        for step: StaticString in ["corbeille_restauration_relecture", "suppression_echec_relecture"] {
            _ = AppModelOperations.documents(db, step: step, current: current, report: report, read: { _ in throw self.sentinel })
        }
        _ = AppModelOperations.printedNumbers(db, filter: DiagnosticOnceFilter(), report: report, read: { _ in throw self.sentinel })
        AppModelOperations.removeDrafts(documentId: docId, report: report, remove: { _ in throw self.sentinel })
        let cause = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 513)
        let expected: [(String, DiagnosticZone, String?)] = [
            ("app_dossier_bench", .app, nil), ("reglages_app_illisibles", .app, nil), ("reglages_lecteur_illisibles", .app, nil),
            ("bibliotheque_dossiers_lecture", .bibliotheque, nil), ("import_copie_non_effacee", .importation, nil),
            ("corbeille_restauration_relecture", .bibliotheque, nil), ("suppression_echec_relecture", .bibliotheque, nil),
            ("pages_numeros_imprimes_lecture", .pages, nil),
            ("suppression_brouillons_non_effaces", .bibliotheque, docId),
        ]
        XCTAssertEqual(events.count, expected.count)
        for (event, item) in zip(events, expected) { assertFallback(event, item.0, zone: item.1, cause: cause, ref: item.2) }
    }
}

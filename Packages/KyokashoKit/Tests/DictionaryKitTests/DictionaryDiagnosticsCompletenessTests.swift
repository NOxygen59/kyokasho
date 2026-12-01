// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
@_spi(Testing) import DiagnosticKit
@testable import DictionaryKit
import GRDB
import XCTest

/// Compléments de la revue R2 de la tranche 5 (`R2-CODEX-E3T5-e26c310.md`, points 2 à 10) : appels réels comptés,
/// états relus exactement, événements complets par étape, annulation, catalogue.
final class DictionaryDiagnosticsCompletenessTests: XCTestCase {
    var root: URL!
    let recorder = Recorder()
    var report: DictionaryOperations.Report { { [recorder] in recorder.add($0) } }
    var events: [DiagnosticEvent] { recorder.events }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-dico-compl-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        StubProtocol.responses = [:]; StubProtocol.errors = [:]; StubProtocol.requests = []; StubProtocol.onRequest = nil
    }

    override func tearDown() { StubProtocol.onRequest = nil; try? FileManager.default.removeItem(at: root) }

    func cause(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch { let ns = error as NSError; return .systeme(domain: .test(ns.domain), code: ns.code) }
        XCTFail("l'appel direct devait échouer"); return .aucune
    }

    func assertAll(_ steps: [String], causes: [DiagnosticCause], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(events.map { $0.step.description }, steps, file: file, line: line)
        XCTAssertEqual(events.count, causes.count, file: file, line: line)
        for (event, cause) in zip(events, causes) {
            XCTAssertEqual(event.level, .erreur, file: file, line: line)
            XCTAssertEqual(event.zone, .dictionnaire, file: file, line: line)
            XCTAssertEqual(event.outcome, .repli, file: file, line: line)
            XCTAssertEqual(event.cause, cause, file: file, line: line)
            XCTAssertNil(event.ref, file: file, line: line)
            XCTAssertNil(event.op, file: file, line: line)
            XCTAssertNil(event.parent, file: file, line: line)
            XCTAssertNil(event.durationMs, file: file, line: line)
            XCTAssertNil(event.memoryMB, file: file, line: line)
            XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
        }
    }

    func database() throws -> DictionaryDatabase {
        let db = try DictionaryDatabase.open(directory: root.appendingPathComponent("Dictionaries"))
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make())
        return db
    }

    func count(_ db: DictionaryDatabase, _ table: String, id: Int64) throws -> Int {
        try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table) WHERE dictionaryId = ?", arguments: [id]) ?? 0 }
    }

    /// Média témoin du dictionnaire (rangé comme l'importeur, sous `Media/<id>`).
    func mediaWitness(_ db: DictionaryDatabase, id: Int64) throws -> URL {
        let file = db.mediaRoot.appendingPathComponent(String(id)).appendingPathComponent("image.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: file)
        return file
    }

    // MARK: - Point 2 : suppression (sites 8 et 22)

    func testDeleteNominalRemovesRowContentAndMediaInOneCall() throws {
        let db = try database()
        let id = try XCTUnwrap(db.dictionaries().first?.id)
        let media = try mediaWitness(db, id: id)
        var calls = 0
        XCTAssertTrue(DictionaryOperations.delete(db, id: id, step: "dictionnaire_suppression_echec", report: report,
                                                  remove: { calls += 1; try $0.deleteDictionary(id: $1) }))
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(try db.dictionaries().isEmpty)
        XCTAssertEqual(try count(db, "term", id: id), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.path))
        XCTAssertTrue(events.isEmpty)
    }

    func testDeleteRefusedBeforeTheFirstBatchKeepsRowContentAndMedia() throws {
        let db = try database()
        let id = try XCTUnwrap(db.dictionaries().first?.id)
        let media = try mediaWitness(db, id: id)
        let terms = try count(db, "term", id: id)
        try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE DELETE ON term BEGIN SELECT RAISE(ABORT, 'refus'); END") }
        let expected = try cause { try db.writer.write { try $0.execute(sql: "DELETE FROM term WHERE dictionaryId = ?", arguments: [id]) } }
        var calls = 0
        XCTAssertFalse(DictionaryOperations.delete(db, id: id, step: "dictionnaire_suppression_echec", report: report,
                                                   remove: { calls += 1; try $0.deleteDictionary(id: $1) }))
        XCTAssertEqual(calls, 1, "aucune reprise")
        XCTAssertEqual(try db.dictionaries().count, 1)
        XCTAssertEqual(try count(db, "term", id: id), terms)
        XCTAssertEqual(try Data(contentsOf: media), Data("png".utf8))
        assertAll(["dictionnaire_suppression_echec"], causes: [expected])
    }

    /// Catalogue : la nouvelle version reste intacte quand le retrait de l'ancienne échoue tard (état partiel).
    func testLateRefusalKeepsTheNewVersionAndLeavesThePartialOldOne() throws {
        let db = try database()
        let oldId = try XCTUnwrap(db.dictionaries().first?.id)
        let oldMedia = try mediaWitness(db, id: oldId)
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make(title: "Nouvelle version", revision: "2"))
        let newId = try XCTUnwrap(db.dictionaries().first { $0.title == "Nouvelle version" }?.id)
        let newTerms = try count(db, "term", id: newId)
        let newMedia = try mediaWitness(db, id: newId)
        try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE DELETE ON dictionary BEGIN SELECT RAISE(ABORT, 'refus'); END") }
        let expected = try cause { try db.writer.write { try $0.execute(sql: "DELETE FROM dictionary WHERE id = ?", arguments: [oldId]) } }
        var calls = 0
        XCTAssertFalse(DictionaryOperations.delete(db, id: oldId, step: "catalogue_ancienne_version_non_retiree", report: report,
                                                   remove: { calls += 1; try $0.deleteDictionary(id: $1) }))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try count(db, "term", id: oldId), 0, "état partiel : termes de l'ancienne déjà retirés")
        XCTAssertNotNil(try db.dictionaries().first { $0.id == oldId }, "ligne de l'ancienne visible")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldMedia.path), "médias de l'ancienne non retirés (après la ligne)")
        XCTAssertEqual(try count(db, "term", id: newId), newTerms, "nouvelle version intacte")
        XCTAssertEqual(try db.dictionaries().first { $0.id == newId }?.title, "Nouvelle version", "ligne de la nouvelle")
        XCTAssertEqual(try Data(contentsOf: newMedia), Data("png".utf8), "média de la nouvelle")
        XCTAssertEqual(try Translator(database: db).findTerms("食べる").first?.expression, "食べる", "contenu de la nouvelle consultable")
        assertAll(["catalogue_ancienne_version_non_retiree"], causes: [expected])
        // La suite : l'ordre applicable est encore tenté.
        try db.writer.write { try $0.execute(sql: "DROP TRIGGER refus") }
        DictionaryOperations.setOrder(db, [newId, oldId], step: "catalogue_ordre_non_enregistre", report: report)
        XCTAssertEqual(try db.dictionaries().map(\.id), [newId, oldId])
    }

    // MARK: - Point 3 : ouverture

    func testReopenReadsIdentityAndContentInOneCall() throws {
        let db = try database()
        let info = try XCTUnwrap(db.dictionaries().first)
        var calls = 0
        let reopened = try XCTUnwrap(DictionaryOperations.open(directory: root.appendingPathComponent("Dictionaries"), report: report,
                                                               open: { calls += 1; return try DictionaryDatabase.open(directory: $0) }))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try reopened.dictionaries().first?.title, info.title)
        XCTAssertEqual(try Translator(database: reopened).findTerms("食べる").first?.expression, "食べる", "contenu témoin relu")
        let broken = root.appendingPathComponent("casse")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 8192).write(to: broken.appendingPathComponent("dictionaries.sqlite"))
        calls = 0
        XCTAssertNil(DictionaryOperations.open(directory: broken, report: report, open: { calls += 1; return try DictionaryDatabase.open(directory: $0) }))
        XCTAssertEqual(calls, 1, "une seule tentative, pas de base de secours")
        XCTAssertEqual(events.count, 1)
    }

    // MARK: - Point 5 : ordre et activation

    func testOrderNominalIsReadBackAndASecondUpdateRefusalRollsBackTheFirst() throws {
        let db = try database()
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make(title: "Second"))
        let ids = try db.dictionaries().compactMap(\.id)
        var calls = 0
        let write: (DictionaryDatabase, [Int64]) throws -> Void = { calls += 1; try $0.setOrder($1) }
        DictionaryOperations.setOrder(db, ids.reversed(), step: "dictionnaire_ordre_non_enregistre", report: report, write: write)
        XCTAssertEqual(try db.dictionaries().map(\.id), ids.reversed(), "ordre exact relu")
        XCTAssertEqual(try db.dictionaries().map(\.priority), [0, 1])
        XCTAssertTrue(events.isEmpty)
        let before = try db.dictionaries()
        // `setOrder(ids)` met à jour `ids[0]` (qui change réellement : il est en 2e position) puis `ids[1]`, refusé.
        let second = ids[1]
        XCTAssertNotEqual(before.firstIndex { $0.id == ids[0] }, 0, "le premier UPDATE modifie bien une valeur")
        try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE UPDATE ON dictionary WHEN NEW.id = \(second) BEGIN SELECT RAISE(ABORT, 'refus'); END") }
        let expected = try cause { try db.setOrder(ids) }
        XCTAssertEqual(try db.dictionaries(), before, "l'appel direct de mesure n'a rien laissé")
        DictionaryOperations.setOrder(db, ids, step: "dictionnaire_ordre_langue_non_enregistre", report: report, write: write)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(try db.dictionaries(), before, "premier UPDATE annulé avec le second")
        assertAll(["dictionnaire_ordre_langue_non_enregistre"], causes: [expected])
    }

    // MARK: - Point 6 : recherche, découpage, annulation native

    func testCappedLookupsRepeatDistinctCauseAndCompleteEvents() throws {
        let db = try database()
        let translator = Translator(database: db)
        let ids = Set(try db.dictionaries().compactMap(\.id))
        XCTAssertEqual(DictionaryOperations.words(db, startingWith: "食", dictionaryIds: ids, filter: DiagnosticOnceFilter(), report: report).first?.expression.hasPrefix("食"), true)
        XCTAssertTrue(DictionaryOperations.words(db, startingWith: "ゑ", dictionaryIds: ids, filter: DiagnosticOnceFilter(), report: report).isEmpty)
        XCTAssertEqual(DictionaryOperations.findKanji(translator, "照", filter: DiagnosticOnceFilter(), report: report)?.entries.first?.onyomi, ["ショウ"])
        XCTAssertNil(DictionaryOperations.findKanji(translator, "龍", filter: DiagnosticOnceFilter(), report: report))
        XCTAssertEqual(DictionaryOperations.segment(translator, "部屋の照明", options: LookupOptions(), filter: DiagnosticOnceFilter(), report: report)
            .compactMap { $0.term?.expression }, ["部屋", "照明"])
        XCTAssertTrue(events.isEmpty)
        let a = NSError(domain: NSCocoaErrorDomain, code: 256), b = NSError(domain: NSCocoaErrorDomain, code: 257)
        let ca = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 256), cb = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 257)
        let filter = DiagnosticOnceFilter()
        var calls = 0
        for error in [a, a, b] {
            _ = DictionaryOperations.words(db, startingWith: "食", dictionaryIds: ids, filter: filter, report: report, read: { _, _, _ in calls += 1; throw error })
            _ = DictionaryOperations.findKanji(translator, "照", filter: filter, report: report, find: { _, _ in calls += 1; throw error })
            _ = DictionaryOperations.segment(translator, "部屋", options: LookupOptions(), filter: filter, report: report, cut: { _, _, _ in calls += 1; throw error })
            _ = DictionaryOperations.findTerms(translator, "部屋", options: LookupOptions(), filter: filter, report: report, find: { _, _, _ in calls += 1; throw error })
        }
        XCTAssertEqual(calls, 12, "chaque appel atteint l'opération, sans limite")
        let steps = ["dictionnaire_mots_lecture", "dictionnaire_kanji_lecture", "dictionnaire_decoupage", "dictionnaire_recherche"]
        assertAll(steps + steps, causes: Array(repeating: ca, count: 4) + Array(repeating: cb, count: 4))
    }

    func testRealSQLFailuresRepeatedForWordsKanjiAndSegment() throws {
        let db = try database()
        let ids = Set(try db.dictionaries().compactMap(\.id))
        try db.writer.write { try $0.execute(sql: "ALTER TABLE term RENAME TO term_cache; ALTER TABLE kanji RENAME TO kanji_cache") }
        let translator = Translator(database: db)
        let wordsCause = try cause { try db.words(startingWith: "食", dictionaryIds: ids) }
        let kanjiCause = try cause { try translator.findKanji("照") }
        translator.invalidate()
        let segCause = try cause { try translator.segment("部屋") }
        translator.invalidate()
        let filter = DiagnosticOnceFilter()
        var w = 0, k = 0, s = 0
        for _ in 0..<2 {
            XCTAssertEqual(DictionaryOperations.words(db, startingWith: "食", dictionaryIds: ids, filter: filter, report: report,
                                                      read: { w += 1; return try $0.words(startingWith: $1, dictionaryIds: $2) }), [])
            XCTAssertNil(DictionaryOperations.findKanji(translator, "照", filter: filter, report: report, find: { k += 1; return try $0.findKanji($1) }))
            XCTAssertEqual(DictionaryOperations.segment(translator, "部屋", options: LookupOptions(), filter: filter, report: report,
                                                        cut: { s += 1; translator.invalidate(); return try $0.segment($1, options: $2) }), [])
        }
        XCTAssertEqual([w, k, s], [2, 2, 2], "chaque appel atteint la vraie lecture")
        assertAll(["dictionnaire_mots_lecture", "dictionnaire_kanji_lecture", "dictionnaire_decoupage"], causes: [wordsCause, kanjiCause, segCause])
    }

    /// Annulation native après un premier mot : `Translator` rend le préfixe calculé, sans exception ni ligne.
    func testNativeCancellationReturnsTheComputedPrefixSilently() async throws {
        let db = try database()
        let translator = Translator(database: db)
        let text = "部屋の照明を書いた"
        let full = try translator.segment(text)
        translator.invalidate()
        let filter = DiagnosticOnceFilter()
        let rec = recorder
        let partial = await Task.detached { () -> [Translator.Segment] in
            translator.beforeSegmentMemoWrite = { withUnsafeCurrentTask { $0?.cancel() }; translator.beforeSegmentMemoWrite = nil }
            return DictionaryOperations.segment(translator, text, options: LookupOptions(), filter: filter, report: { rec.add($0) })
        }.value
        XCTAssertFalse(partial.isEmpty, "préfixe non vide")
        XCTAssertLessThan(partial.count, full.count, "plus court que le découpage complet")
        XCTAssertEqual(partial.first?.term?.expression, full.first?.term?.expression)
        XCTAssertTrue(events.isEmpty)
    }

    func testOtherErrorInACancelledTaskStillEmits() async throws {
        let rec = recorder
        let filter = DiagnosticOnceFilter()
        await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = DictionaryOperations.readLocalAudio(URL(fileURLWithPath: "/x"), filter: filter, report: { rec.add($0) },
                                                    read: { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError) })
        }.value
        XCTAssertEqual(events.count, 1, "tâche annulée, mais l'erreur n'est pas une annulation")
        assertAll(["dictionnaire_audio_local_lecture"], causes: [.systeme(domain: .test(NSCocoaErrorDomain), code: NSFileReadNoPermissionError)])
    }

    // MARK: - Point 7 : fichiers et lexique

    func testSite21OracleIsTheFolderRemovalItself() throws {
        let folder = root.appendingPathComponent("DictionaryDownload-y")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: folder.appendingPathComponent("a.zip"))
        XCTAssertEqual(chmod(folder.path, 0o500), 0)
        addTeardownBlock { chmod(folder.path, 0o755) }
        let twin = root.appendingPathComponent("jumeau")
        try FileManager.default.createDirectory(at: twin, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: twin.appendingPathComponent("a.zip"))
        XCTAssertEqual(chmod(twin.path, 0o500), 0)
        let expected = try cause { try FileManager.default.removeItem(at: twin) }
        XCTAssertEqual(chmod(twin.path, 0o755), 0)
        var calls = 0
        DictionaryOperations.removeTemporary(folder, report: report, remove: { calls += 1; try FileManager.default.removeItem(at: $0) })
        XCTAssertEqual(calls, 1)
        assertAll(["catalogue_temporaire_non_efface"], causes: [expected])
    }

    func testSite24MissingFileAndZipWithoutIndex() throws {
        let missing = root.appendingPathComponent("absent.zip")
        let c1 = try cause { try BundledLexicon.revision(of: missing) }
        XCTAssertNil(DictionaryOperations.bundledRevision(of: missing, report: report))
        let noIndex = root.appendingPathComponent("sans-index.zip")
        let archive = try ZIPFoundationShim.create(noIndex)
        _ = archive
        let c2 = try cause { try BundledLexicon.revision(of: noIndex) }
        XCTAssertNil(DictionaryOperations.bundledRevision(of: noIndex, report: report))
        assertAll(["catalogue_revision_lexique_illisible", "catalogue_revision_lexique_illisible"], causes: [c1, c2])
    }

    func testSite27DecisionThenMove() throws {
        let target = root.appendingPathComponent("dest.zip")
        var reads = 0, moves = 0
        let attributes: (String) throws -> [FileAttributeKey: Any] = { reads += 1; return try FileManager.default.attributesOfItem(atPath: $0) }
        let move: (URL, URL) throws -> Void = { moves += 1; try FileManager.default.moveItem(at: $0, to: $1) }
        // Nominal : déplacé.
        let ok = root.appendingPathComponent("ok.zip")
        try Data(repeating: 1, count: 2000).write(to: ok)
        try DictionaryOperations.acceptDownload(ok, to: target, expected: 2000, report: report, attributes: attributes, move: move)
        XCTAssertEqual([reads, moves], [1, 1])
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        // Source présente mais refusée (trop grosse) : aucune tentative de déplacement, source et destination intactes.
        let big = root.appendingPathComponent("gros.zip")
        try Data(repeating: 2, count: 3000).write(to: big)
        let other = root.appendingPathComponent("dest2.zip")
        XCTAssertThrowsError(try DictionaryOperations.acceptDownload(big, to: other, expected: 10, report: report,
                                                                     attributes: { reads += 1; _ = $0; return [.size: Int64(9_000_000)] }, move: move)) {
            XCTAssertEqual(($0 as? URLError)?.code, .cannotDecodeContentData)
        }
        XCTAssertEqual([reads, moves], [2, 1])
        XCTAssertTrue(FileManager.default.fileExists(atPath: big.path), "source gardée")
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path), "aucun déplacement")
        // Taille absente sans exception : refus, aucune ligne.
        XCTAssertThrowsError(try DictionaryOperations.acceptDownload(big, to: other, expected: 10, report: report,
                                                                     attributes: { reads += 1; _ = $0; return [:] }, move: move))
        XCTAssertEqual([reads, moves], [3, 1])
        XCTAssertTrue(events.isEmpty)
        // Attributs en exception (absence comprise) : ligne et refus, aucun déplacement.
        let missing = root.appendingPathComponent("absent.zip")
        let expected = try cause { try FileManager.default.attributesOfItem(atPath: missing.path) }
        XCTAssertThrowsError(try DictionaryOperations.acceptDownload(missing, to: other, expected: 2000, report: report,
                                                                     attributes: attributes, move: move)) {
            XCTAssertEqual(($0 as? URLError)?.code, .cannotDecodeContentData)
        }
        XCTAssertEqual([reads, moves], [4, 1])
        assertAll(["catalogue_taille_telechargement"], causes: [expected])
    }

    // MARK: - Point 8 : boucle du catalogue

    @MainActor
    func testPublishedUpdatesLoop() async throws {
        let ok = URL(string: "https://catalogue.test/ok.json")!, newer = URL(string: "https://catalogue.test/neuf.json")!
        let down = URL(string: "https://catalogue.test/panne.json")!, bad = URL(string: "https://catalogue.test/casse.json")!
        let skipped = URL(string: "https://catalogue.test/non-installe.json")!, cancelled = URL(string: "https://catalogue.test/annule.json")!
        StubProtocol.responses[ok.absoluteString] = (200, Data(#"{"title":"A","revision":"1","format":3}"#.utf8))
        StubProtocol.responses[newer.absoluteString] = (200, Data(#"{"title":"B","revision":"5","format":3}"#.utf8))
        StubProtocol.responses[bad.absoluteString] = (200, Data("pas du json".utf8))
        StubProtocol.errors[down.absoluteString] = URLError(.timedOut)
        StubProtocol.errors[cancelled.absoluteString] = URLError(.cancelled)
        let filter = DiagnosticOnceFilter()
        let only = await DictionaryOperations.publishedUpdates([
            .init(id: "panne", indexURL: down, installed: { ("P", "1") }),
            .init(id: "casse", indexURL: bad, installed: { ("C", "1") }),
            .init(id: "annule", indexURL: cancelled, installed: { ("X", "1") }),
            .init(id: "non", indexURL: skipped, installed: { nil }),
        ], session: StubProtocol.session, filter: filter, report: report)
        XCTAssertFalse(only.reached, "aucune entrée décodée : pas atteint")
        XCTAssertTrue(only.found.isEmpty)
        XCTAssertFalse(StubProtocol.requests.contains { $0.url == skipped }, "non installée : aucune requête")
        XCTAssertTrue(StubProtocol.requests.contains { $0.url == cancelled }, "annulée : requête atteinte, silence")
        let expectedDecode = try cause { try YomitanIndex.decode(Data("pas du json".utf8)) }
        assertAll(["catalogue_index_telechargement", "catalogue_index_illisible"],
                  causes: [.systeme(domain: .test(NSURLErrorDomain), code: URLError.timedOut.rawValue), expectedDecode])
        let mixed = await DictionaryOperations.publishedUpdates([
            .init(id: "a", indexURL: ok, installed: { ("A", "1") }),
            .init(id: "b", indexURL: newer, installed: { ("B", "4") }),
            .init(id: "panne", indexURL: down, installed: { ("P", "1") }),
        ], session: StubProtocol.session, filter: filter, report: report)
        XCTAssertTrue(mixed.reached)
        XCTAssertEqual(Set(mixed.found.keys), ["b"], "seule la version plus récente")
        XCTAssertEqual(events.count, 2, "même cause déjà émise : plafond")
    }

    /// État partagé entre la session (fil réseau) et les lectures sur l'acteur principal.
    final class CatalogState: @unchecked Sendable {
        private let lock = NSLock()
        private var laterInstalled = false, removedInstalled = true
        private var log: [String] = []
        func installDuringFirstRequest() { lock.withLock { laterInstalled = true; removedInstalled = false } }
        func read(_ id: String) -> (later: Bool, removed: Bool) {
            lock.withLock { log.append("lecture:" + id); return (laterInstalled, removedInstalled) }
        }
        func request(_ url: URL) { lock.withLock { log.append("requête:" + url.lastPathComponent) } }
        var trace: [String] { lock.withLock { log } }
    }

    /// L'état installé est relu à chaque entrée, après l'attente réseau de la précédente (comme la boucle d'origine) :
    /// l'état change **pendant** la première requête (reçue par la session locale, avant sa réponse).
    @MainActor
    func testInstalledStateIsReadAfterEachSuspension() async throws {
        let first = URL(string: "https://catalogue.test/premier.json")!, later = URL(string: "https://catalogue.test/ensuite.json")!
        let removed = URL(string: "https://catalogue.test/retire.json")!
        StubProtocol.responses[first.absoluteString] = (200, Data(#"{"title":"P","revision":"1","format":3}"#.utf8))
        StubProtocol.responses[later.absoluteString] = (200, Data(#"{"title":"E","revision":"9","format":3}"#.utf8))
        StubProtocol.responses[removed.absoluteString] = (200, Data(#"{"title":"R","revision":"9","format":3}"#.utf8))
        let state = CatalogState()
        StubProtocol.onRequest = { url in
            state.request(url)
            if url == first { state.installDuringFirstRequest() }
        }
        let result = await DictionaryOperations.publishedUpdates([
            .init(id: "premier", indexURL: first, installed: { _ = state.read("premier"); return ("P", "1") }),
            .init(id: "ensuite", indexURL: later, installed: { state.read("ensuite").later ? ("E", "1") : nil }),
            .init(id: "retire", indexURL: removed, installed: { state.read("retire").removed ? ("R", "1") : nil }),
        ], session: StubProtocol.session, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(state.trace, ["lecture:premier", "requête:premier.json", "lecture:ensuite", "requête:ensuite.json", "lecture:retire"],
                       "chaque lecture suit la réponse précédente")
        XCTAssertEqual(result.found["ensuite"]?.revision, "9", "installé pendant l'attente : vérifié, index rendu")
        XCTAssertEqual(Set(result.found.keys), ["ensuite"])
        XCTAssertFalse(StubProtocol.requests.contains { $0.url == removed }, "retiré pendant l'attente : aucune requête")
    }

    func testNetworkCancellationIsSilentAndOtherErrorInACancelledTaskEmits() async throws {
        let cancelled = URL(string: "https://audio.test/annule.mp3")!, refused = URL(string: "https://audio.test/refuse.mp3")!
        StubProtocol.errors[cancelled.absoluteString] = URLError(.cancelled)
        StubProtocol.errors[refused.absoluteString] = URLError(.cannotConnectToHost)
        let filter = DiagnosticOnceFilter()
        let rec = recorder
        let none = await DictionaryOperations.downloadAudio(cancelled, session: StubProtocol.session, filter: filter, report: { rec.add($0) })
        XCTAssertNil(none)
        XCTAssertTrue(StubProtocol.requests.contains { $0.url == cancelled }, "requête atteinte")
        XCTAssertTrue(events.isEmpty, "annulation réseau : silence")
        // Dans une tâche déjà annulée, `URLSession` lève une annulation avant toute requête : silence (constaté, pas une
        // autre erreur). Le témoin « autre erreur dans une tâche annulée » est fait sur la lecture locale
        // (`testOtherErrorInACancelledTaskStillEmits`).
        let session = StubProtocol.session
        await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = await DictionaryOperations.downloadAudio(refused, session: session, filter: filter, report: { rec.add($0) })
        }.value
        XCTAssertFalse(StubProtocol.requests.contains { $0.url == refused }, "tâche annulée : aucune requête")
        XCTAssertTrue(events.isEmpty)
        // Hors tâche annulée, la même erreur réseau est bien émise (événement complet).
        _ = await DictionaryOperations.downloadAudio(refused, session: session, filter: filter, report: { rec.add($0) })
        XCTAssertTrue(StubProtocol.requests.contains { $0.url == refused })
        assertAll(["dictionnaire_audio_telechargement"], causes: [.systeme(domain: .test(NSURLErrorDomain), code: URLError.cannotConnectToHost.rawValue)])
    }

    // MARK: - Point 9 : audio

    func testValidSyntheticAudioCreatesAPlayerSilently() throws {
        XCTAssertNotNil(DictionaryOperations.player(data: Self.silentWAV(), report: report))
        XCTAssertTrue(events.isEmpty)
    }

    /// WAV PCM 16 bits mono, 8 kHz, 0,1 s de silence.
    static func silentWAV() -> Data {
        let samples = 800, bytes = samples * 2
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + bytes)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(bytes)); d.append(Data(count: bytes))
        return d
    }
}

import ZIPFoundation

/// Archive zip valide sans `index.json` (site 24).
enum ZIPFoundationShim {
    static func create(_ url: URL) throws -> Archive {
        let archive = try Archive(url: url, accessMode: .create)
        let data = Data("x".utf8)
        try archive.addEntry(with: "autre.json", type: .file, uncompressedSize: Int64(data.count),
                             provider: { position, size in data.subdata(in: Int(position)..<Int(position) + size) })
        return archive
    }
}

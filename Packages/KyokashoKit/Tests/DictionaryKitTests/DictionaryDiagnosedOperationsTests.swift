// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
@_spi(Testing) import DiagnosticKit
@testable import DictionaryKit
import GRDB
import XCTest

/// Réponses locales pour `URLSession` (aucun réseau public) : statut, données ou erreur par URL ; compte les requêtes.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [String: (status: Int, data: Data)] = [:]
    nonisolated(unsafe) static var errors: [String: Error] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    /// Appelé à la réception d'une requête, **avant** la réponse (pour changer un état pendant l'attente réseau).
    nonisolated(unsafe) static var onRequest: ((URL) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!.absoluteString
        Self.requests.append(request)
        Self.onRequest?(request.url!)
        if let error = Self.errors[url] { client?.urlProtocol(self, didFailWithError: error); return }
        let (status, data) = Self.responses[url] ?? (404, Data())
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }
}

/// PLAN-DIAG-001 E3 tranche 5 (inventaire `E3-T5-INVENTAIRE-DICTIONNAIRES-v2.md`, AV-DIAG-006) : même repli, événement
/// complet sur une vraie erreur, silence sinon (passage prouvé). Base et fichiers temporaires.
final class DictionaryDiagnosedOperationsTests: XCTestCase {
    var root: URL!
    var events: [DiagnosticEvent] = []
    var report: DictionaryOperations.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-dico-diag-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        events = []
        StubProtocol.responses = [:]; StubProtocol.errors = [:]; StubProtocol.requests = []
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func cause(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch { let ns = error as NSError; return .systeme(domain: .test(ns.domain), code: ns.code) }
        XCTFail("l'appel direct devait échouer"); return .aucune
    }

    func assertFallback(_ event: DiagnosticEvent?, _ step: String, cause: DiagnosticCause, file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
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

    func restrict(_ url: URL, _ mode: mode_t) {
        XCTAssertEqual(chmod(url.path, mode), 0, "droits retirés")
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { XCTAssertEqual(chmod(url.path, 0o755), 0, "droits rétablis") } }
    }

    func loadedDatabase() throws -> DictionaryDatabase {
        let db = try DictionaryDatabase.open(directory: root.appendingPathComponent("Dictionaries"))
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make())
        return db
    }

    func execute(_ db: DictionaryDatabase, _ sql: String) throws { try db.writer.write { try $0.execute(sql: sql) } }

    // MARK: - Sites 3 et 4

    func testSite3AudioFolder() throws {
        let folder = root.appendingPathComponent("a/b/Audio")
        var calls = 0
        let create: (URL) throws -> Void = { calls += 1; try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
        DictionaryOperations.createFolder(folder, report: report, create: create)
        DictionaryOperations.createFolder(folder, report: report, create: create)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(events.isEmpty, "créé puis existant : silence")
        let locked = root.appendingPathComponent("verrou")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        restrict(locked, 0o500)
        let target = locked.appendingPathComponent("Audio")
        let expected = try cause { try FileManager.default.createDirectory(at: locked.appendingPathComponent("x"), withIntermediateDirectories: true) }
        DictionaryOperations.createFolder(target, report: report, create: create)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "dictionnaire_dossier_audio", cause: expected)
    }

    func testSite4OpenNominalAndCorruptFile() throws {
        let fresh = root.appendingPathComponent("neuf")
        XCTAssertNotNil(DictionaryOperations.open(directory: fresh, report: report), "création normale dans un dossier neuf")
        let db = try loadedDatabase()
        let count = try db.dictionaries().count
        let reopened = try XCTUnwrap(DictionaryOperations.open(directory: root.appendingPathComponent("Dictionaries"), report: report))
        XCTAssertEqual(try reopened.dictionaries().count, count, "réouverture : données témoins relues")
        XCTAssertEqual(count, 1)
        XCTAssertTrue(events.isEmpty)
        let broken = root.appendingPathComponent("casse")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        let file = broken.appendingPathComponent("dictionaries.sqlite")
        let garbage = Data(repeating: 0x42, count: 8192)
        try garbage.write(to: file)
        let expected = try cause { try DictionaryDatabase.open(directory: broken) }
        try garbage.write(to: file) // l'appel direct a pu toucher le fichier : même témoin pour l'appel instrumenté
        XCTAssertNil(DictionaryOperations.open(directory: broken, report: report))
        XCTAssertEqual(try Data(contentsOf: file), garbage, "aucun effacement ni remplacement")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "dictionnaire_base_ouverture", cause: expected)
    }

    // MARK: - Sites 7 à 11

    func testSite7ListIsCappedAndReadsEachTime() throws {
        let db = try loadedDatabase()
        let filter = DiagnosticOnceFilter()
        XCTAssertEqual(DictionaryOperations.dictionaries(db, filter: filter, report: report).count, 1)
        try execute(db, "ALTER TABLE dictionary RENAME TO dictionary_cache")
        let expected = try cause { try db.dictionaries() }
        var reads = 0
        let read: (DictionaryDatabase) throws -> [DictionaryInfo] = { reads += 1; return try $0.dictionaries() }
        XCTAssertEqual(DictionaryOperations.dictionaries(db, filter: filter, report: report, read: read), [])
        XCTAssertEqual(DictionaryOperations.dictionaries(db, filter: filter, report: report, read: read), [])
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "dictionnaire_liste_lecture", cause: expected)
    }

    func testSite8DeleteRefusedBeforeTheFirstBatchKeepsEverything() throws {
        let db = try loadedDatabase()
        let id = try XCTUnwrap(db.dictionaries().first?.id)
        let terms = try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM term") }
        try execute(db, "CREATE TRIGGER refus BEFORE DELETE ON term BEGIN SELECT RAISE(ABORT, 'refus'); END")
        let expected = try cause { try db.writer.write { try $0.execute(sql: "DELETE FROM term WHERE rowid = -1 OR 1") } }
        XCTAssertFalse(DictionaryOperations.delete(db, id: id, step: "dictionnaire_suppression_echec", report: report))
        XCTAssertEqual(try db.dictionaries().count, 1, "ligne gardée")
        XCTAssertEqual(try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM term") }, terms, "termes gardés")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "dictionnaire_suppression_echec", cause: expected)
    }

    /// Refus tardif : la suppression n'est pas atomique ; l'état partiel est relu tel quel, sans rattrapage.
    func testSite22LateRefusalLeavesAPartialStateAndIsReported() throws {
        let db = try loadedDatabase()
        let id = try XCTUnwrap(db.dictionaries().first?.id)
        try execute(db, "CREATE TRIGGER refus BEFORE DELETE ON dictionary BEGIN SELECT RAISE(ABORT, 'refus'); END")
        let expected = try cause { try db.writer.write { try $0.execute(sql: "DELETE FROM dictionary WHERE id = -1 OR 1") } }
        XCTAssertFalse(DictionaryOperations.delete(db, id: id, step: "catalogue_ancienne_version_non_retiree", report: report))
        XCTAssertEqual(try db.dictionaries().count, 1, "la ligne reste visible")
        XCTAssertEqual(try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM term") }, 0, "termes déjà retirés : état partiel")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "catalogue_ancienne_version_non_retiree", cause: expected)
    }

    func testDeleteNominalIsSilent() throws {
        let db = try loadedDatabase()
        let id = try XCTUnwrap(db.dictionaries().first?.id)
        XCTAssertTrue(DictionaryOperations.delete(db, id: id, step: "dictionnaire_suppression_echec", report: report))
        XCTAssertTrue(try db.dictionaries().isEmpty)
        XCTAssertTrue(events.isEmpty)
    }

    func testSites9To11And23WritesRefusedKeepTheState() throws {
        let db = try loadedDatabase()
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make(title: "Second"))
        let before = try db.dictionaries()
        let ids = before.compactMap(\.id)
        try execute(db, "CREATE TRIGGER refus BEFORE UPDATE ON dictionary BEGIN SELECT RAISE(ABORT, 'refus'); END")
        let expected = try cause { try db.setOrder(ids.reversed()) }
        DictionaryOperations.setEnabled(db, false, id: ids[0], report: report)
        for step: StaticString in ["dictionnaire_ordre_langue_non_enregistre", "dictionnaire_ordre_non_enregistre", "catalogue_ordre_non_enregistre"] {
            DictionaryOperations.setOrder(db, ids.reversed(), step: step, report: report)
        }
        XCTAssertEqual(try db.dictionaries(), before, "état relu inchangé")
        XCTAssertEqual(events.map { $0.step.description },
                       ["dictionnaire_activation_non_enregistree", "dictionnaire_ordre_langue_non_enregistre",
                        "dictionnaire_ordre_non_enregistre", "catalogue_ordre_non_enregistre"])
        for event in events { assertFallback(event, event.step.description, cause: expected) }
        events = []
        try execute(db, "DROP TRIGGER refus")
        DictionaryOperations.setEnabled(db, false, id: ids[0], report: report)
        DictionaryOperations.setOrder(db, ids.reversed(), step: "dictionnaire_ordre_non_enregistre", report: report)
        XCTAssertEqual(try db.dictionaries().first { $0.id == ids[0] }?.enabled, false)
        XCTAssertTrue(events.isEmpty, "nominal : silence")
    }

    // MARK: - Sites 12 à 15

    func testSites12To15NominalAndRealFailures() throws {
        let db = try loadedDatabase()
        let translator = Translator(database: db)
        let ids = Set(try db.dictionaries().compactMap(\.id))
        let filter = DiagnosticOnceFilter()
        XCTAssertEqual(DictionaryOperations.findTerms(translator, "食べる", options: LookupOptions(), filter: filter, report: report).first?.expression, "食べる")
        XCTAssertTrue(DictionaryOperations.findTerms(translator, "ゑゑゑ", options: LookupOptions(), filter: filter, report: report).isEmpty, "sans correspondance : silence")
        XCTAssertFalse(DictionaryOperations.words(db, startingWith: "食", dictionaryIds: ids, filter: filter, report: report).isEmpty)
        XCTAssertNotNil(DictionaryOperations.findKanji(translator, "照", filter: filter, report: report))
        XCTAssertFalse(DictionaryOperations.segment(translator, "部屋の照明", options: LookupOptions(), filter: filter, report: report).isEmpty)
        XCTAssertTrue(events.isEmpty)
        try execute(db, "ALTER TABLE term RENAME TO term_cache")
        try execute(db, "ALTER TABLE kanji RENAME TO kanji_cache")
        translator.invalidate()
        var calls = 0
        let find: (Translator, String, LookupOptions) throws -> [TermResult] = { calls += 1; return try $0.findTerms($1, options: $2) }
        XCTAssertEqual(DictionaryOperations.findTerms(translator, "照明", options: LookupOptions(), filter: filter, report: report, find: find), [])
        XCTAssertEqual(DictionaryOperations.findTerms(translator, "部屋", options: LookupOptions(), filter: filter, report: report, find: find), [])
        XCTAssertEqual(calls, 2, "chaque appel atteint la vraie recherche")
        XCTAssertEqual(DictionaryOperations.words(db, startingWith: "食", dictionaryIds: ids, filter: filter, report: report), [])
        XCTAssertNil(DictionaryOperations.findKanji(translator, "照", filter: filter, report: report))
        XCTAssertEqual(DictionaryOperations.segment(translator, "部屋の照明", options: LookupOptions(), filter: filter, report: report), [])
        XCTAssertEqual(events.map { $0.step.description },
                       ["dictionnaire_recherche", "dictionnaire_mots_lecture", "dictionnaire_kanji_lecture", "dictionnaire_decoupage"],
                       "une émission par étape (plafond)")
        let expectedTerms = try cause { try translator.findTerms("照明") }
        assertFallback(events.first, "dictionnaire_recherche", cause: expectedTerms)
    }

    func testCancellationIsNeverAFallback() {
        let cut: (Translator, String, LookupOptions) throws -> [Translator.Segment] = { _, _, _ in throw CancellationError() }
        let translator = Translator(database: try! DictionaryDatabase.inMemory())
        XCTAssertEqual(DictionaryOperations.segment(translator, "x", options: LookupOptions(), filter: DiagnosticOnceFilter(), report: report, cut: cut), [])
        XCTAssertTrue(events.isEmpty, "annulation injectée : silence")
    }

    /// Annulation native : `Translator.segment` rend un résultat partiel (pas une exception), sans ligne.
    func testNativeSegmentCancellationReturnsAPartialResultSilently() async throws {
        let db = try loadedDatabase()
        let translator = Translator(database: db)
        let filter = DiagnosticOnceFilter()
        let recorder = Recorder()
        let task = Task.detached { () -> [Translator.Segment] in
            withUnsafeCurrentTask { $0?.cancel() }
            return DictionaryOperations.segment(translator, String(repeating: "部屋の照明", count: 50), options: LookupOptions(),
                                                filter: filter, report: { recorder.add($0) })
        }
        _ = await task.value
        XCTAssertTrue(recorder.events.isEmpty)
    }

    // MARK: - Sites 16, 17, 19

    func testSite16LocalAudio() throws {
        let file = root.appendingPathComponent("son.mp3")
        try Data("son".utf8).write(to: file)
        let filter = DiagnosticOnceFilter()
        XCTAssertEqual(DictionaryOperations.readLocalAudio(file, filter: filter, report: report), Data("son".utf8))
        XCTAssertNil(DictionaryOperations.readLocalAudio(root.appendingPathComponent("absent.mp3"), filter: filter, report: report))
        XCTAssertTrue(events.isEmpty, "absent : silence")
        let locked = root.appendingPathComponent("verrou")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let inside = locked.appendingPathComponent("son.mp3")
        try Data("x".utf8).write(to: inside)
        restrict(locked, 0)
        let expected = try cause { try Data(contentsOf: inside) }
        XCTAssertNil(DictionaryOperations.readLocalAudio(inside, filter: filter, report: report))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "dictionnaire_audio_local_lecture", cause: expected)
    }

    func testSite17AudioDownload() async throws {
        let ok = URL(string: "https://audio.test/ok.mp3")!, small = URL(string: "https://audio.test/petit.mp3")!
        let pod = URL(string: "https://assets.languagepod101.test/x.mp3")!, down = URL(string: "https://audio.test/panne.mp3")!
        let nf = URL(string: "https://audio.test/404.mp3")!
        StubProtocol.responses[ok.absoluteString] = (200, Data(repeating: 1, count: 2000))
        StubProtocol.responses[small.absoluteString] = (200, Data(repeating: 1, count: 10))
        StubProtocol.responses[pod.absoluteString] = (200, Data(repeating: 1, count: 52288))
        StubProtocol.errors[down.absoluteString] = URLError(.notConnectedToInternet)
        let session = StubProtocol.session
        let filter = DiagnosticOnceFilter()
        let recorder = Recorder()
        let got = await DictionaryOperations.downloadAudio(ok, session: session, filter: filter, report: { recorder.add($0) })
        XCTAssertEqual(got?.count, 2000)
        XCTAssertEqual(StubProtocol.requests.first?.timeoutInterval, 8)
        XCTAssertEqual(StubProtocol.requests.first?.cachePolicy, .returnCacheDataElseLoad)
        for url in [small, pod, nf] {
            let none = await DictionaryOperations.downloadAudio(url, session: session, filter: filter, report: { recorder.add($0) })
            XCTAssertNil(none)
        }
        XCTAssertTrue(recorder.events.isEmpty, "rejets HTTP, taille, faux enregistrement : silence")
        let failed = await DictionaryOperations.downloadAudio(down, session: session, filter: filter, report: { recorder.add($0) })
        XCTAssertNil(failed)
        XCTAssertEqual(StubProtocol.requests.count, 5, "chaque appel a atteint la session")
        XCTAssertEqual(recorder.events.count, 1)
        assertFallback(recorder.events.first, "dictionnaire_audio_telechargement",
                       cause: .systeme(domain: .test(NSURLErrorDomain), code: URLError.notConnectedToInternet.rawValue))
    }

    func testSite19PlayerRejectsNonAudio() throws {
        let expected = try cause { try AVAudioPlayerProbe.make(Data("pas un son".utf8)) }
        XCTAssertNil(DictionaryOperations.player(data: Data("pas un son".utf8), report: report))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "dictionnaire_audio_lecteur", cause: expected)
    }

    // MARK: - Sites 21, 24 à 27

    func testSite21TemporaryFolder() throws {
        let folder = root.appendingPathComponent("DictionaryDownload-x")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: folder.appendingPathComponent("a.zip"))
        restrict(folder, 0o500)
        let expected = try cause { try FileManager.default.removeItem(at: folder.appendingPathComponent("a.zip")) }
        DictionaryOperations.removeTemporary(folder, report: report)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "gardé")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "catalogue_temporaire_non_efface", cause: expected)
        XCTAssertEqual(chmod(folder.path, 0o755), 0)
        events = []
        DictionaryOperations.removeTemporary(folder, report: report)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        DictionaryOperations.removeTemporary(folder, report: report)
        XCTAssertTrue(events.isEmpty, "succès puis absent : silence")
    }

    func testSite24BundledRevision() throws {
        XCTAssertEqual(DictionaryOperations.bundledRevision(of: try FakeDictionary.make(revision: "7"), report: report), "7")
        XCTAssertTrue(events.isEmpty)
        let bad = root.appendingPathComponent("lexique.zip")
        try Data("pas un zip".utf8).write(to: bad)
        let expected = try cause { try BundledLexicon.revision(of: bad) }
        XCTAssertNil(DictionaryOperations.bundledRevision(of: bad, report: report))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "catalogue_revision_lexique_illisible", cause: expected)
    }

    func testSites25And26PublishedIndex() async throws {
        let good = URL(string: "https://catalogue.test/ok/index.json")!, broken = URL(string: "https://catalogue.test/casse/index.json")!
        let down = URL(string: "https://catalogue.test/panne/index.json")!
        StubProtocol.responses[good.absoluteString] = (200, Data(#"{"title":"T","revision":"2","format":3}"#.utf8))
        StubProtocol.responses[broken.absoluteString] = (200, Data("pas du json".utf8))
        StubProtocol.errors[down.absoluteString] = URLError(.timedOut)
        let filter = DiagnosticOnceFilter()
        let recorder = Recorder()
        let index = await DictionaryOperations.publishedIndex(good, session: StubProtocol.session, filter: filter, report: { recorder.add($0) })
        XCTAssertEqual(index?.revision, "2")
        XCTAssertTrue(recorder.events.isEmpty)
        let none1 = await DictionaryOperations.publishedIndex(down, session: StubProtocol.session, filter: filter, report: { recorder.add($0) })
        let none2 = await DictionaryOperations.publishedIndex(broken, session: StubProtocol.session, filter: filter, report: { recorder.add($0) })
        XCTAssertNil(none1)
        XCTAssertNil(none2)
        XCTAssertEqual(recorder.events.map { $0.step.description }, ["catalogue_index_telechargement", "catalogue_index_illisible"])
        assertFallback(recorder.events.first, "catalogue_index_telechargement", cause: .systeme(domain: .test(NSURLErrorDomain), code: URLError.timedOut.rawValue))
        let expected = try cause { try YomitanIndex.decode(Data("pas du json".utf8)) }
        assertFallback(recorder.events.last, "catalogue_index_illisible", cause: expected)
    }

    func testSite27DownloadedSize() throws {
        let file = root.appendingPathComponent("t.zip")
        try Data(repeating: 1, count: 321).write(to: file)
        XCTAssertEqual(DictionaryOperations.downloadedSize(file, report: report), 321)
        XCTAssertTrue(events.isEmpty)
        let locked = root.appendingPathComponent("verrou")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let inside = locked.appendingPathComponent("t.zip")
        try Data("x".utf8).write(to: inside)
        restrict(locked, 0)
        let expected = try cause { try FileManager.default.attributesOfItem(atPath: inside.path) }
        XCTAssertEqual(DictionaryOperations.downloadedSize(inside, report: report), 0, "0 : l'appelant refuse, inchangé")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "catalogue_taille_telechargement", cause: expected)
    }

    // MARK: - Confidentialité

    func testRenderedLineCarriesNoDictionaryData() throws {
        let sentinel = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                               userInfo: [NSLocalizedDescriptionKey: "照明-sentinelle", NSFilePathErrorKey: "/private/Audio/照明.mp3"])
        _ = DictionaryOperations.readLocalAudio(root.appendingPathComponent("照明.mp3"), filter: DiagnosticOnceFilter(), report: report,
                                                read: { _ in throw sentinel })
        XCTAssertEqual(events.count, 1)
        let line = DiagnosticLine.event(try XCTUnwrap(events.first), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("[erreur] [dictionnaire] étape=dictionnaire_audio_local_lecture issue=repli"), line)
        for leak in ["照明", "sentinelle", "/private", ".mp3", "doc="] { XCTAssertFalse(line.contains(leak), line) }
    }
}

/// Erreur réelle d'initialisation du lecteur (mêmes données) pour l'oracle du site 19.
enum AVAudioPlayerProbe {
    static func make(_ data: Data) throws -> Any { try AVAudioPlayerShim(data: data) }
}

typealias AVAudioPlayerShim = AVAudioPlayer

/// Récepteur sûr entre fils (tâches détachées, sessions).
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [DiagnosticEvent] = []
    func add(_ e: DiagnosticEvent) { lock.withLock { stored.append(e) } }
    var events: [DiagnosticEvent] { lock.withLock { stored } }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
@testable import OCRKit
import ReaderCore
import XCTest

/// E4 lot L4 (`E4-L4-CONTRAT.md` § 2 et § 5) : le **vrai** `OCRService` (base en mémoire, moteurs factices), vrai
/// `DiagnosticJourney`, vrai centre local en mode détaillé relié à un vrai journal jetable ; toutes les lignes relues sur
/// le disque, en multiplicité, avec oracles littéraux. Synchronisé sur l'état du service, jamais sur des délais.
final class OCRPageJourneyTests: XCTestCase {
    // MARK: - Moteurs factices

    /// Moteur immédiat : rend `lines` lignes au texte sentinelle, ou lève `error`.
    private final class InstantEngine: OCREngine, @unchecked Sendable {
        let id = "MoteurSecret-instant-\(UUID().uuidString)"
        let lines: Int
        let error: Error?
        private let lock = NSLock(); private var calls = 0
        init(lines: Int = 2, error: Error? = nil) { self.lines = lines; self.error = error }
        var callCount: Int { lock.withLock { calls } }
        func recognize(_ input: OCRInput) async throws -> OCRPage {
            lock.withLock { calls += 1 }
            if let error { throw error }
            return OCRPage(engine: id, lines: (0..<lines).map { _ in OCRPageJourneyTests.line("ContenuSecret") }, durationMs: 1)
        }
    }

    /// Moteur retenu jusqu'à `release()` ; coopératif : s'arrête à l'annulation, sinon l'ignore.
    private final class GateEngine: OCREngine, @unchecked Sendable {
        let id = "MoteurSecret-porte-\(UUID().uuidString)"
        let cooperative: Bool
        private let lock = NSLock()
        private var released = false, starts = 0
        init(cooperative: Bool) { self.cooperative = cooperative }
        var startCount: Int { lock.withLock { starts } }
        func release() { lock.withLock { released = true } }
        func recognize(_ input: OCRInput) async throws -> OCRPage {
            lock.withLock { starts += 1 }
            while !lock.withLock({ released }) {
                if cooperative, Task.isCancelled { throw CancellationError() }
                Thread.sleep(forTimeInterval: 0.002)
            }
            return OCRPage(engine: id, lines: [OCRPageJourneyTests.line("ContenuSecret")], durationMs: 1)
        }
    }

    /// Moteur retenu jusqu'à `release()`, puis qui lève `failure` (vraie panne, non annulante) ; ignore l'annulation.
    private final class FailingGateEngine: OCREngine, @unchecked Sendable {
        let id = "MoteurSecret-panne-\(UUID().uuidString)"
        let failure: NSError
        private let lock = NSLock(); private var released = false, starts = 0
        init(_ failure: NSError) { self.failure = failure }
        var startCount: Int { lock.withLock { starts } }
        func release() { lock.withLock { released = true } }
        func recognize(_ input: OCRInput) async throws -> OCRPage {
            lock.withLock { starts += 1 }
            while !lock.withLock({ released }) { Thread.sleep(forTimeInterval: 0.002) }
            throw failure
        }
    }

    /// Moteur à porte **par lecture** (numéro de démarrage) ; non coopératif : ignore l'annulation (moteur natif).
    private final class RunGateEngine: OCREngine, @unchecked Sendable {
        let id = "MoteurSecret-portes-\(UUID().uuidString)"
        private let lock = NSLock()
        private var released: Set<Int> = [], starts = 0
        var startCount: Int { lock.withLock { starts } }
        func release(_ run: Int) { lock.withLock { _ = released.insert(run) } }
        func recognize(_ input: OCRInput) async throws -> OCRPage {
            let run = lock.withLock { () -> Int in starts += 1; return starts }
            while !lock.withLock({ released.contains(run) }) { Thread.sleep(forTimeInterval: 0.002) }
            return OCRPage(engine: id, lines: [OCRPageJourneyTests.line("ContenuSecret")], durationMs: run)
        }
    }

    /// Imite le couple Cocoa d'annulation sans être une erreur attestée : une erreur, pas une annulation.
    private struct Imitation: CustomNSError {
        static var errorDomain: String { NSCocoaErrorDomain }
        var errorCode: Int { NSUserCancelledError }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: "DescriptionSecrete"] }
    }

    static func line(_ text: String) -> OCRLine {
        OCRLine(text: text, box: NormBox(x: 0.1, y: 0.1, w: 0.2, h: 0.05), charBoxes: [], measuredCharBoxes: false,
                vertical: false, confidence: 1)
    }

    // MARK: - Montage

    private let url = URL(fileURLWithPath: "/CheminSecret/NomSecret.pdf")
    /// Identifiant fixe : sa référence courte, avec le sel 0 du centre partagé jamais installé dans les tests, est le
    /// littéral `a0fsja`, établi à part (FNV-1a 64 bits recalculé hors Swift), pas par le calcul testé.
    private let docId = "doc-IdentifiantSecret-fixe"
    private let docRef = "a0fsja"
    private var folder: URL!
    private var diagnostics: DiagnosticStore!
    private var center: DiagnosticCenter!
    private var writes = Writes()
    private var database: AppDatabase!
    /// Parcours fabriqués par le service, dans l'ordre (pour la barrière et le compteur de fins par objet).
    private let made = Made()

    final class Writes: @unchecked Sendable {
        private let lock = NSLock(); private var done = 0; private var failed = 0
        func add(_ ok: Bool) { lock.withLock { done += 1; if !ok { failed += 1 } } }
        var count: Int { lock.withLock { done } }
        var failures: Int { lock.withLock { failed } }
    }
    final class Made: @unchecked Sendable {
        private let lock = NSLock(); private var list: [DiagnosticJourney] = []
        func add(_ j: DiagnosticJourney) { lock.withLock { list.append(j) } }
        var all: [DiagnosticJourney] { lock.withLock { list } }
    }

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        try database.save(LibraryDocument(id: docId, title: "TitreSecret", originalFileName: "NomSecret.pdf", pageCount: 3, fileSize: 1))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("l4-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        diagnostics = DiagnosticStore(folder: folder)
        XCTAssertEqual(diagnostics.migrate(storedRevision: 0) { _ in }, .ready)
        center = DiagnosticCenter()
        writes = Writes()
        let store = diagnostics!, writes = writes, lock = NSLock()
        _ = center.install(sink: { e in
            lock.withLock { writes.add(store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0), timeZone: Self.utc) + "\n")) }
        }, salt: 1)
        center.setDetailed(true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// Service relié au centre local : horloge fixe (`t=0ms`), pas de mémoire ; chaque parcours fabriqué est retenu.
    private func service() -> OCRService {
        let center = self.center!, made = self.made
        return OCRService(database: database, postProcess: nil, journey: { id in
            let j = DiagnosticJourney(.ocr, "ocr", ref: DiagnosticCenter.shared.ref(id), report: { e, l in center.emit(l, e) },
                                      wants: { center.wants($0) }, now: { 0 }, memory: { nil })
            made.add(j)
            return j
        })
    }

    // MARK: - Lecture du journal

    static let utc = TimeZone(identifier: "UTC")!
    static let stamp = "1970-01-01T00:00:00.000Z"
    struct Line: Hashable { var level: String; var zone: String; var fields: [String: String] }

    static func parse(_ raw: String) -> Line? {
        let tokens = raw.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard tokens.count >= 3, tokens[0] == stamp, tokens[1].hasPrefix("["), tokens[1].hasSuffix("]"), tokens[2].hasPrefix("["),
              tokens[2].hasSuffix("]") else { return nil }
        var fields: [String: String] = [:]
        for token in tokens.dropFirst(3) {
            guard let eq = token.firstIndex(of: "=") else { return nil }
            let key = String(token[..<eq])
            guard fields[key] == nil else { return nil }
            fields[key] = String(token[token.index(after: eq)...])
        }
        guard fields["étape"] != nil, fields["issue"] != nil else { return nil }   // champs obligatoires, sans déballage forcé
        return Line(level: String(tokens[1].dropFirst().dropLast()), zone: String(tokens[2].dropFirst().dropLast()), fields: fields)
    }
    static func key(_ l: Line) -> String {
        "[\(l.level)] [\(l.zone)] " + l.fields.keys.sorted().map { "\($0)=\(l.fields[$0]!)" }.joined(separator: " ")
    }
    static let sentinels = ["IdentifiantSecret", "TitreSecret", "NomSecret", "CheminSecret", "DescriptionSecrete", "ContenuSecret",
                             "MoteurSecret",   // identifiants des moteurs factices
                             "doc-Id"]         // préfixe brut de l'identifiant (de la longueur de `doc`)

    var doc: String { docRef }

    /// Barrière bornée de chaque parcours fabriqué, puis relecture des octets : comparaison complète en multiplicité ;
    /// aucune fin en trop ; aucune sentinelle ; suite exacte par objet (`op`, `parent`), ordre écarté seulement pour une
    /// clé partagée. `expected` est donné objet par objet, dans l'ordre de fabrication.
    /// `interchangeable` : indices (ordre de fabrication) des seuls appels dont l'ordre de reprise par l'acteur est
    /// légitimement libre ; tous les autres objets sont liés à leur suite attendue par leur ordre de fabrication.
    private func assertJournal(_ expected: [[Line]], interchangeable: Set<Int> = [], file: StaticString = #filePath,
                               line: UInt = #line) throws {
        let objects = made.all
        XCTAssertEqual(objects.count, expected.count, "nombre de parcours ouverts", file: file, line: line)
        for (i, object) in objects.enumerated() {
            guard object.flush() else { return XCTFail("remise de l'objet \(i) non finie à temps", file: file, line: line) }
            XCTAssertTrue(object.isClosed, "issue réservée (objet \(i))", file: file, line: line)
            XCTAssertEqual(object.extraFinishes, 0, "fins en trop (objet \(i))", file: file, line: line)
        }
        XCTAssertEqual(writes.failures, 0, file: file, line: line)
        // Aucun parcours ouvert : le journal peut ne pas exister (l'ancienne lecture de partage le tenait pour vide).
        let bytes = FileManager.default.fileExists(atPath: diagnostics.journal.path) ? try Data(contentsOf: diagnostics.journal) : Data()
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertEqual(Self.sentinels.filter { text.contains($0) }, [], "sentinelles écrites", file: file, line: line)
        var raw = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if raw.last == "" { raw.removeLast() }
        XCTAssertFalse(raw.contains(""), "aucune ligne vide intérieure", file: file, line: line)
        XCTAssertEqual(writes.count, raw.count, "une écriture par ligne", file: file, line: line)
        let parsed = raw.map(Self.parse)
        XCTAssertFalse(parsed.contains { $0 == nil }, "ligne illisible ou à clé répétée", file: file, line: line)
        let got = parsed.compactMap { $0 }
        // Clés (`op`, `parent`) : un objet dont la clé est partagée (tirage d'`op` sans contrôle de collision, v5 § 1)
        // a des lignes indiscernables de celles de l'autre ; seuls ces objets-là perdent l'appariement et l'ordre.
        let keys = objects.map { "\($0.op.text)|\($0.parent?.text ?? "")" }
        let shared = Set(keys.filter { k in keys.filter { $0 == k }.count > 1 })
        func steps(_ lines: [Line]) -> [String] { lines.map { "\($0.fields["étape"] ?? "?")/\($0.fields["issue"] ?? "?")" } }
        // L4 n'a jamais de `parent` ; toute ligne doit porter l'`op` d'un objet fabriqué (contrôlé avant l'appariement).
        XCTAssertEqual(got.filter { $0.fields["parent"] != nil }.map(Self.key), [], "aucun parent en L4", file: file, line: line)
        func mine(_ o: DiagnosticJourney) -> [Line] { got.filter { $0.fields["op"] == o.op.text && $0.fields["parent"] == o.parent?.text } }
        // Objets à clé distincte : liés à **leur** suite attendue par l'ordre de fabrication ; seuls les indices déclarés
        // `interchangeable` peuvent être permutés entre eux. Suite ordonnée puis lignes avec le vrai `op`.
        var free = expected.indices.filter { interchangeable.contains($0) }
        var used = Set<Int>()
        for (i, object) in objects.enumerated() where !shared.contains(keys[i]) {
            let lines = mine(object)
            // Objet en trop (ex. parcours ouvert sur un cache réutilisé) : échec nommé, jamais un débordement d'indice.
            guard i < expected.count else {
                XCTFail("parcours en trop (objet \(i)) : \(steps(lines))", file: file, line: line); continue
            }
            var index = i
            if interchangeable.contains(i) {
                guard let match = free.first(where: { steps(expected[$0]) == steps(lines) }) else {
                    XCTFail("suite inattendue pour l'objet interchangeable \(i) : \(steps(lines))", file: file, line: line); continue
                }
                free.removeAll { $0 == match }; index = match
            }
            used.insert(index)
            XCTAssertEqual(steps(lines), steps(expected[index]), "suite ordonnée de l'objet \(i)", file: file, line: line)
            let want = expected[index].map { var l = $0; l.fields["op"] = object.op.text; return l }
            XCTAssertEqual(lines.map(Self.key).sorted(), want.map(Self.key).sorted(), "lignes de l'objet \(i)", file: file, line: line)
        }
        let unused = expected.indices.filter { !used.contains($0) }.map { expected[$0] }
        // Objets à clé partagée : leurs lignes, sans `op`, égales en multiplicité aux suites attendues restantes.
        func strip(_ l: Line) -> String { var c = l; c.fields["op"] = nil; return Self.key(c) }
        let sharedLines = got.filter { l in objects.indices.contains { shared.contains(keys[$0]) && l.fields["op"] == objects[$0].op.text } }
        XCTAssertEqual(sharedLines.map(strip).sorted(), unused.flatMap { $0 }.map(strip).sorted(), "objets à clé partagée",
                       file: file, line: line)
        // Aucune ligne étrangère : toute ligne relue appartient à un objet fabriqué.
        let ops = Set(objects.map(\.op.text))
        XCTAssertEqual(got.filter { !ops.contains($0.fields["op"] ?? "") }.map(Self.key), [], "lignes hors parcours",
                       file: file, line: line)
    }

    /// Ligne attendue (sans `op`, ajouté à la comparaison) : zone `ocr`, `doc` = référence courte, `t=0ms` sur l'issue.
    private func l(_ step: String, _ issue: String, level: String = "info", cause: String? = nil, counts: [String: String] = [:],
                   doc: String? = nil) -> Line {
        var f = ["étape": step, "issue": issue, "doc": doc ?? self.doc]
        f["cause"] = cause
        if !["debut", "etape"].contains(issue) { f["t"] = "0ms" }
        f.merge(counts) { a, _ in a }
        return Line(level: level, zone: "ocr", fields: f)
    }

    private struct NeverTrue: Error, CustomStringConvertible { let description: String }
    private func eventually(_ what: String, _ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !(await condition()) {
            guard Date() < deadline else { throw NeverTrue(description: "jamais vrai : \(what)") }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    // MARK: - Cas

    /// (b) puis (a) : lecture lancée réussie, puis la même page relue depuis le cache — aucune ligne de plus.
    func testLaunchedReadThenCacheReuseWritesNothingMore() async throws {
        let engine = InstantEngine(lines: 3); OCRService.register(engine)
        let s = service()
        _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id)
        _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id)
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "succes", counts: ["lignes": "3", "force": "0"])]])
    }

    /// (c) lecture forcée : un parcours même si le cache existe, `force=1`.
    func testForcedReadIsJournaledWithForceCount() async throws {
        let engine = InstantEngine(lines: 1); OCRService.register(engine)
        let s = service()
        _ = try await s.page(documentId: docId, url: url, pageIndex: 1, engine: engine.id)
        _ = try await s.page(documentId: docId, url: url, pageIndex: 1, engine: engine.id, force: true)
        let read = [l("ocr", "debut"), l("lecture", "etape")]
        try assertJournal([read + [l("ocr", "succes", counts: ["lignes": "1", "force": "0"])],
                           read + [l("ocr", "succes", counts: ["lignes": "1", "force": "1"])]])
    }

    /// (d) moteur introuvable : début puis erreur, sans jalon ni compte.
    func testUnknownEngineIsAnErrorWithoutMilestone() async throws {
        let s = service()
        do { _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: "absent-\(UUID().uuidString)"); XCTFail("levée attendue") }
        catch { XCTAssertEqual(error as? OCRError, .pageUnavailable) }
        try assertJournal([[l("ocr", "debut"), l("ocr", "erreur", level: "erreur", cause: "OCRKit.OCRError#2")]])
    }

    /// (e) moteur qui lève une erreur Cocoa (sentinelles dans `userInfo`) : `lecture` puis `erreur` à cause littérale.
    func testEngineErrorKeepsMilestoneAndLiteralCause() async throws {
        let failure = NSError(domain: NSCocoaErrorDomain, code: 513,
                              userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete", NSFilePathErrorKey: "/CheminSecret/NomSecret.pdf"])
        let engine = InstantEngine(error: failure); OCRService.register(engine)
        let s = service()
        do { _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id); XCTFail("levée attendue") }
        catch { XCTAssertTrue((error as NSError) === failure, "la même erreur est relancée à l'appelant") }
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#513")]])
    }

    /// (f) appelant annulé pendant la lecture : `annule` sans cause.
    func testCancelledCallerIsCancelledWithoutCause() async throws {
        let engine = GateEngine(cooperative: true); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let caller = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("moteur démarré") { engine.startCount == 1 }
        caller.cancel()
        do { _ = try await caller.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")]])
    }

    /// (g) deux appelants sur la même lecture : deux objets sans lien, l'un `lecture`, l'autre `attente`, deux succès.
    func testJoiningCallerIsItsOwnObjectWithAttente() async throws {
        let engine = GateEngine(cooperative: true); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let first = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("première lecture en cours") { await s.lectureState(key).running }
        let second = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("deux appelants") { await s.lectureState(key).waiters == 2 }
        engine.release()
        _ = try await first.value; _ = try await second.value
        XCTAssertEqual(engine.startCount, 1, "une seule lecture du moteur")
        let ok = l("ocr", "succes", counts: ["lignes": "1", "force": "0"])
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), ok], [l("ocr", "debut"), l("attente", "etape"), ok]])
    }

    /// (h) lecture abandonnée encore en cours, puis nouvel appelant : `attente_abandon` (une fois) puis `lecture`.
    func testCallerAfterAbandonWaitsThenLaunches() async throws {
        let engine = GateEngine(cooperative: false); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let first = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("moteur démarré") { engine.startCount == 1 }
        first.cancel()
        try await eventually("lecture abandonnée") { await s.lectureState(key).abandoned }
        let second = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("attente de la fin réelle") { await s.lectureState(key).waitingOnAbandoned == 1 }
        engine.release()
        do { _ = try await first.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        _ = try await second.value
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")],
                           [l("ocr", "debut"), l("attente_abandon", "etape"), l("lecture", "etape"),
                            l("ocr", "succes", counts: ["lignes": "1", "force": "0"])]])
    }

    /// (i) changement de pages pendant la lecture : `annule`.
    func testPageMutationDuringReadIsCancelled() async throws {
        let engine = GateEngine(cooperative: true); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let caller = Task { try await s.page(documentId: id, url: url, pageIndex: 2, engine: engine.id) }
        try await eventually("moteur démarré") { engine.startCount == 1 }
        await s.beginPageMutation(documentId: id)
        do { _ = try await caller.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        await s.endPageMutation(documentId: id)
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")]])
    }

    /// Annulé avant tout travail (tâche déjà annulée) : aucun parcours ouvert.
    func testCancelledBeforeAnyWorkOpensNothing() async throws {
        let engine = InstantEngine(); OCRService.register(engine)
        let s = service(), id = docId, url = self.url
        let caller = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id)
        }
        do { _ = try await caller.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        try assertJournal([])
    }

    // MARK: - Cas ajoutés (passage 1 du contrat)

    func testReferenceLiteralMatchesTheSharedCenter() {
        XCTAssertEqual(DiagnosticCenter.shared.ref(docId).text, docRef, "sel 0 du centre partagé non installé")
    }

    /// Cache valide : aucun objet, moteur non rappelé ; `force` sur ce cache : moteur rappelé, `force=1`.
    func testValidCacheOpensNothingAndForceReadsAgain() async throws {
        let engine = InstantEngine(lines: 3); OCRService.register(engine)
        let s = service()
        _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id)
        _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id)
        XCTAssertEqual(engine.callCount, 1, "cache réutilisé : moteur non rappelé")
        _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id, force: true)
        XCTAssertEqual(engine.callCount, 2, "lecture forcée : moteur rappelé")
        let read = [l("ocr", "debut"), l("lecture", "etape")]
        try assertJournal([read + [l("ocr", "succes", counts: ["lignes": "3", "force": "0"])],
                           read + [l("ocr", "succes", counts: ["lignes": "3", "force": "1"])]])
    }

    /// Appel pendant un changement de pages : aucun objet, annulation.
    func testCallDuringPageMutationOpensNothing() async throws {
        let engine = InstantEngine(); OCRService.register(engine)
        let s = service()
        await s.beginPageMutation(documentId: docId)
        do { _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: engine.id); XCTFail("annulation attendue") }
        catch { XCTAssertTrue(error is CancellationError) }
        await s.endPageMutation(documentId: docId)
        XCTAssertEqual(engine.callCount, 0)
        try assertJournal([])
    }

    /// Annulations Cocoa et URL levées par le moteur : `annule` sans cause ; imitation : `erreur` littérale mesurée
    /// (`autre#3072` : le socle ne garde pas un domaine déclaré par un type non attesté).
    func testAttestedCancellationsAndImitation() async throws {
        let cocoa = InstantEngine(error: CocoaError(.userCancelled)), url = InstantEngine(error: URLError(.cancelled))
        let fake = InstantEngine(error: Imitation())
        [cocoa, url, fake].forEach { OCRService.register($0) }
        let s = service()
        for (page, engine) in [(0, cocoa), (1, url), (2, fake)] {
            do { _ = try await s.page(documentId: docId, url: self.url, pageIndex: page, engine: engine.id); XCTFail("levée attendue") } catch {}
        }
        let read = [l("ocr", "debut"), l("lecture", "etape")]
        try assertJournal([read + [l("ocr", "annule")], read + [l("ocr", "annule")],
                           read + [l("ocr", "erreur", level: "erreur", cause: "autre#3072")]])
    }

    /// Créateur annulé alors qu'un coappelant attend : créateur `annule`, coappelant `succes`, cache écrit.
    func testCreatorCancelledWhileJoinerSucceedsAndCacheIsWritten() async throws {
        let engine = GateEngine(cooperative: true); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let creator = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("lecture en cours") { await s.lectureState(key).running }
        let joiner = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("deux appelants") { await s.lectureState(key).waiters == 2 }
        creator.cancel()
        try await eventually("créateur parti") { await s.lectureState(key).waiters == 1 }
        engine.release()
        do { _ = try await creator.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        _ = try await joiner.value
        let cached = await s.cached(documentId: id, pageIndex: 0, engine: engine.id)
        XCTAssertNotNil(cached, "cache écrit")
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")],
                           [l("ocr", "debut"), l("attente", "etape"), l("ocr", "succes", counts: ["lignes": "1", "force": "0"])]])
    }

    /// Écriture du cache en panne (document absent de la base, moteur sain) : `erreur` à la cause réellement levée,
    /// mesurée : `GRDB.DatabaseError#787` (contrainte de clé étrangère SQLite, code étendu).
    func testCacheWriteFailureIsAnErrorOfTheCreator() async throws {
        let engine = InstantEngine(lines: 2); OCRService.register(engine)
        let s = service()
        do { _ = try await s.page(documentId: "doc-IdentifiantSecret-absent", url: url, pageIndex: 0, engine: engine.id); XCTFail("levée attendue") }
        catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(engine.callCount, 1)
        try assertJournal([[l("ocr", "debut", doc: "mmy521"), l("lecture", "etape", doc: "mmy521"),
                            l("ocr", "erreur", level: "erreur", cause: "GRDB.DatabaseError#787", doc: "mmy521")]])
    }

    /// Deux appelants attendent la fin d'une lecture abandonnée : l'un relance (`lecture`), l'autre rejoint (`attente`).
    func testTwoCallersWaitingOnAbandonOneLaunchesOneJoins() async throws {
        let engine = RunGateEngine(); OCRService.register(engine)
        defer { (1...3).forEach(engine.release) }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let first = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("lecture 1 démarrée") { engine.startCount == 1 }
        first.cancel()
        try await eventually("lecture 1 abandonnée") { await s.lectureState(key).abandoned }
        let second = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        let third = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("deux attentes d'abandon") { await s.lectureState(key).waitingOnAbandoned == 2 }
        engine.release(1)
        try await eventually("lecture 2 démarrée") { engine.startCount == 2 }
        try await eventually("relance rejointe") { await s.lectureState(key).waiters == 2 }
        engine.release(2)
        do { _ = try await first.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        _ = try await second.value; _ = try await third.value
        XCTAssertEqual(engine.startCount, 2, "une seule relance")
        let ok = l("ocr", "succes", counts: ["lignes": "1", "force": "0"])
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")],
                           [l("ocr", "debut"), l("attente_abandon", "etape"), l("lecture", "etape"), ok],
                           [l("ocr", "debut"), l("attente_abandon", "etape"), l("attente", "etape"), ok]], interchangeable: [1, 2])
    }

    /// Attente d'abandon annulée : `debut, attente_abandon, annule`, sans autre jalon ni relance.
    func testCancelledWhileWaitingOnAbandon() async throws {
        let engine = RunGateEngine(); OCRService.register(engine)
        defer { (1...2).forEach(engine.release) }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let first = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("lecture 1 démarrée") { engine.startCount == 1 }
        first.cancel()
        try await eventually("lecture 1 abandonnée") { await s.lectureState(key).abandoned }
        let second = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("attente d'abandon") { await s.lectureState(key).waitingOnAbandoned == 1 }
        second.cancel()
        engine.release(1)
        for task in [first, second] {
            do { _ = try await task.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        }
        XCTAssertEqual(engine.startCount, 1, "aucune relance")
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")],
                           [l("ocr", "debut"), l("attente_abandon", "etape"), l("ocr", "annule")]])
    }

    /// Changement de pages avec lecture engagée : `annule`, pas de cache périmé, puis un nouvel appel utilisable.
    func testPageMutationThenNewCallIsUsable() async throws {
        let engine = GateEngine(cooperative: true); OCRService.register(engine)
        let s = service(), id = docId, url = self.url
        let caller = Task { try await s.page(documentId: id, url: url, pageIndex: 1, engine: engine.id) }
        try await eventually("moteur démarré") { engine.startCount == 1 }
        await s.beginPageMutation(documentId: id)
        do { _ = try await caller.value; XCTFail("annulation attendue") } catch { XCTAssertTrue(error is CancellationError) }
        await s.endPageMutation(documentId: id)
        let stale = await s.cached(documentId: id, pageIndex: 1, engine: engine.id)
        XCTAssertNil(stale, "pas de cache périmé")
        engine.release()
        _ = try await s.page(documentId: id, url: url, pageIndex: 1, engine: engine.id)
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "annule")],
                           [l("ocr", "debut"), l("lecture", "etape"), l("ocr", "succes", counts: ["lignes": "1", "force": "0"])]])
    }

    /// Mode normal : seules les `erreur` sont écrites (début, jalons, succès et annulations filtrés) ; mêmes contrôles
    /// complets par objet (remise, issue réservée, aucune fin en trop) et comparaison stricte des octets : rien pour
    /// l'appel réussi, la seule ligne d'erreur complète pour l'autre.
    func testNormalModeWritesOnlyErrors() async throws {
        center.setDetailed(false)
        let ok = InstantEngine(lines: 1), bad = InstantEngine(error: NSError(domain: NSCocoaErrorDomain, code: 513))
        [ok, bad].forEach { OCRService.register($0) }
        let s = service()
        _ = try await s.page(documentId: docId, url: url, pageIndex: 0, engine: ok.id)
        do { _ = try await s.page(documentId: docId, url: url, pageIndex: 1, engine: bad.id); XCTFail("levée attendue") } catch {}
        try assertJournal([[], [l("ocr", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#513")]])
    }

    /// « Au plus une fois » : le crochet appelé plusieurs fois ne pose qu'un jalon `attente_abandon` (témoin direct ;
    /// le raccord dans la boucle est prouvé par le diff).
    func testAbandonMilestoneIsWrittenOnce() throws {
        let made = self.made, center = self.center!
        let trace = OCRPageJourney({ id in
            let j = DiagnosticJourney(.ocr, "ocr", ref: DiagnosticCenter.shared.ref(id), report: { e, l in center.emit(l, e) },
                                      wants: { center.wants($0) }, now: { 0 }, memory: { nil })
            made.add(j); return j
        }, documentId: docId)
        trace.waitingOnAbandoned()   // avant l'ouverture : rien
        trace.begin(); trace.begin()  // une seule ouverture
        trace.waitingOnAbandoned(); trace.waitingOnAbandoned(); trace.waitingOnAbandoned()
        trace.launched()
        trace.succeeded(OCRPage(engine: "x", lines: [Self.line("ContenuSecret")], durationMs: 1), force: false)
        try assertJournal([[l("ocr", "debut"), l("attente_abandon", "etape"), l("lecture", "etape"),
                            l("ocr", "succes", counts: ["lignes": "1", "force": "0"])]])
    }

    /// Fabrique de production : zone `ocr`, racine sans parent (son raccord au centre partagé est prouvé par le diff).
    func testProductionFactoryOpensAnOCRRoot() {
        let j = OCRPageJourney.app("doc-IdentifiantSecret-fixe")
        XCTAssertEqual(j.zone, .ocr)
        XCTAssertNil(j.parent)
        j.cancel("ocr")   // fermée : rien d'ouvert ne reste (centre partagé sans récepteur : rien n'est écrit)
    }

    // MARK: - Cas ajoutés (passage 2 du contrat)

    /// Appel **forcé** qui rejoint une lecture non forcée en cours : un seul démarrage, `lecture force=0` et
    /// `attente force=1` (le drapeau est celui de l'appel, aussi pour un rejoint).
    func testForcedJoinerKeepsItsOwnForceFlag() async throws {
        let engine = GateEngine(cooperative: true); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let creator = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("lecture en cours") { await s.lectureState(key).running }
        let forced = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id, force: true) }
        try await eventually("deux appelants") { await s.lectureState(key).waiters == 2 }
        engine.release()
        _ = try await creator.value; _ = try await forced.value
        XCTAssertEqual(engine.startCount, 1, "un seul démarrage du moteur")
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "succes", counts: ["lignes": "1", "force": "0"])],
                           [l("ocr", "debut"), l("attente", "etape"), l("ocr", "succes", counts: ["lignes": "1", "force": "1"])]])
    }

    /// Vraie panne du moteur alors que le créateur est annulé (un coappelant garde la lecture) : les deux reçoivent la
    /// **même** erreur originale et réservent `erreur` (cause littérale, sans compte) — jamais `annule` sur le seul
    /// drapeau d'annulation.
    func testRealEngineFailureReachesACancelledCreatorAsAnError() async throws {
        let failure = NSError(domain: NSCocoaErrorDomain, code: 513, userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete"])
        let engine = FailingGateEngine(failure); OCRService.register(engine)
        defer { engine.release() }
        let s = service(), id = docId, url = self.url
        let key = "\(id)#0#\(engine.id)#r0"
        let creator = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("lecture en cours") { await s.lectureState(key).running }
        let joiner = Task { try await s.page(documentId: id, url: url, pageIndex: 0, engine: engine.id) }
        try await eventually("deux appelants") { await s.lectureState(key).waiters == 2 }
        creator.cancel()
        try await eventually("créateur retiré du comptage") { await s.lectureState(key).waiters == 1 }
        engine.release()
        for task in [creator, joiner] {
            do { _ = try await task.value; XCTFail("panne attendue") }
            catch { XCTAssertTrue((error as NSError) === failure, "erreur originale relancée telle quelle") }
        }
        let failed = l("ocr", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#513")
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), failed], [l("ocr", "debut"), l("attente", "etape"), failed]])
    }

    // MARK: - Cas ajoutés (revue du code, passage 1)

    /// Succès à deux lignes (avec ceux à 1 et 3 ailleurs : un `lignes` constant ne passe pas).
    func testSuccessWithTwoLines() async throws {
        let engine = InstantEngine(lines: 2); OCRService.register(engine)
        _ = try await service().page(documentId: docId, url: url, pageIndex: 2, engine: engine.id)
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "succes", counts: ["lignes": "2", "force": "0"])]])
    }

    /// Le harnais refuse une ligne en trop portant l'`op` d'un objet fabriqué et un `parent` inattendu.
    func testHarnessRejectsAnExtraLineWithUnexpectedParent() async throws {
        let engine = InstantEngine(lines: 1); OCRService.register(engine)
        _ = try await service().page(documentId: docId, url: url, pageIndex: 0, engine: engine.id)
        let object = try XCTUnwrap(made.all.first)
        XCTAssertTrue(object.flush())
        center.emit(.info, DiagnosticEvent(.info, .ocr, "lecture", outcome: .etape, op: object.op, parent: .new(),
                                           ref: DiagnosticCenter.shared.ref(docId)))
        XCTExpectFailure("ligne en trop à parent inattendu : le harnais doit échouer")
        try assertJournal([[l("ocr", "debut"), l("lecture", "etape"), l("ocr", "succes", counts: ["lignes": "1", "force": "0"])]])
    }
}

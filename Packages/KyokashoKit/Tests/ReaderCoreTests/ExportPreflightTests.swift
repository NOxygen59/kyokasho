// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
import OCRKit
@testable import ReaderCore
import ReviewKit
import XCTest

/// E4 option A, A3 (inventaire `E4-A3-INVENTAIRE-EXPORT-v2.md` et conditions de Codex § 6) : le **même**
/// `ExportPreflight` que l'app, avec les **vraies** lectures E3 (`ExportReads.annotations` sur une base en mémoire,
/// `ReviewStoreReads.exportCards` sur un magasin jetable), fautes injectées à la source, vrai parcours, vrai centre relié
/// à un vrai journal jetable. Chaque cas vérifie **séparément** ce que voit l'écran (`Screen`) et toutes les lignes
/// écrites sur le disque (multiplicité comprise, niveau et zone compris).
final class ExportPreflightTests: XCTestCase {
    let docId = "doc-IdentifiantSecret"
    var db: AppDatabase!
    var cardsRoot: URL!
    var cards: ReviewStore!
    var folder: URL!
    var diagnostics: DiagnosticStore!
    var center: DiagnosticCenter!
    var writes = Writes()   // lu aussi par les témoins A4 (extension, ExportA4Tests.swift)

    /// Écritures du récepteur de test, sérialisées ; `wait` attend leur fin avec une borne et échoue au dépassement.
    final class Writes: @unchecked Sendable {
        private let lock = NSLock(); private var done = 0; private var failed = 0
        func add(_ ok: Bool) { lock.withLock { done += 1; if !ok { failed += 1 } } }
        var count: Int { lock.withLock { done } }
        var failures: Int { lock.withLock { failed } }
    }

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
        try db.save(LibraryDocument(id: docId, title: "TitreSecret", originalFileName: "NomSecret.pdf", pageCount: 5, fileSize: 1))
        cardsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("a3-cartes-\(UUID().uuidString)")
        cards = try ReviewStore.open(directory: cardsRoot)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("a3-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        diagnostics = DiagnosticStore(folder: folder)
        XCTAssertEqual(diagnostics.migrate(storedRevision: 0) { _ in }, .ready)
        center = DiagnosticCenter()
        writes = Writes()   // compteur propre à chaque montage
        let store = diagnostics!, writes = writes, lock = NSLock()
        _ = center.install(sink: { e in
            lock.withLock { writes.add(store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0), timeZone: Self.utc) + "\n")) }
        }, salt: 1)
        center.setDetailed(true)
    }

    override func tearDown() {
        for url in [cardsRoot, folder].compactMap({ $0 }) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Aides

    static let utc = TimeZone(identifier: "UTC")!
    /// Horodatage fixe de toutes les lignes (horloge et fuseau fixés au montage).
    static let stamp = "1970-01-01T00:00:00.000Z"

    /// Racine `export` comme dans l'app (référence du document par le centre partagé, comme les lecteurs E3).
    func journey() -> DiagnosticJourney {
        let center = self.center!
        return DiagnosticJourney(.export, "export", ref: DiagnosticCenter.shared.ref(docId),
                                 report: { e, l in center.emit(l, e) }, wants: { center.wants($0) }, now: { 0 },
                                 memory: { nil })   // horloge monotone fixe : durée `t=0ms` sur chaque fin
    }
    var forward: ExportPreflight.Capture { let center = self.center!; return { center.emit($0.level, $0) } }
    var doc: String { DiagnosticCenter.shared.ref(docId).text }

    func ocrJSON(_ text: String, edited: Bool = false) throws -> Data {
        var line = OCRLine(text: text, box: NormBox(x: 0.1, y: 0.1, w: 0.2, h: 0.05), charBoxes: [], measuredCharBoxes: false,
                           vertical: false, confidence: 1)
        if edited { line.edited = true }
        return try JSONEncoder().encode(OCRPage(engine: "e", lines: [line], durationMs: 1))
    }

    func seed() throws {
        for page in [1, 4] {
            try db.save(Highlight(documentId: docId, pageIndex: page, rects: [], color: .yellow, text: "surligné \(page)"))
            try db.save(PageComment(documentId: docId, pageIndex: page, body: "note \(page)"))
        }
        // Deux OCR valides de la même page : le plus récent, corrigé à la main, doit l'emporter (ordre par date).
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 1, engine: "récent", json: try ocrJSON("récent", edited: true),
                                    durationMs: 1, createdAt: Date(timeIntervalSince1970: 200)))
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 1, engine: "ancien", json: try ocrJSON("ancien"),
                                    durationMs: 1, createdAt: Date(timeIntervalSince1970: 100)))
        try db.save(InkDrawing(documentId: docId, pageIndex: 2, data: Data([7, 7, 7])), isEmpty: false)
        try db.save(InkDrawing(documentId: docId, pageIndex: 4, data: Data([9])), isEmpty: false)   // hors plage
        try db.save(OCRResultRecord(documentId: docId, pageIndex: 2, engine: "abîmé", json: Data("ContenuSecret".utf8), durationMs: 1,
                                    createdAt: Date(timeIntervalSince1970: 300)))
    }

    /// Vraie lecture des annotations, sources injectées.
    func readAnnotations(_ sources: ExportReads.AnnotationSources = .init(), filter: DiagnosticOnceFilter = DiagnosticOnceFilter())
        -> (@escaping ExportPreflight.Capture) throws -> ExportAnnotations {
        let db = self.db!, docId = self.docId
        return { capture in try ExportReads.annotations(db, documentId: docId, pages: 1...2, sources: sources, filter: filter, report: capture) }
    }

    var templateId: Int64 { get throws { try XCTUnwrap(try cards.templates().first?.id) } }

    /// Vraie lecture des cartes, `read` du magasin injectable.
    func readCards(_ read: ((ReviewStore) throws -> [StudyCard])? = nil, calls: Calls? = nil) throws
        -> (@escaping ExportPreflight.Capture) throws -> [StudyCard]? {
        let store = cards!, docId = self.docId, template = try templateId
        return { capture in
            calls?.add("lecture")
            if let read { return try ReviewStoreReads.exportCards(store, documentId: docId, templateId: template, report: capture, read: read) }
            return try ReviewStoreReads.exportCards(store, documentId: docId, templateId: template, report: capture)
        }
    }

    final class Calls: @unchecked Sendable {
        private let lock = NSLock(); private var items: [String] = []
        func add(_ s: String) { lock.withLock { items.append(s) } }
        var all: [String] { lock.withLock { items } }
    }

    struct Line: Hashable { var level: String; var zone: String; var fields: [String: String] }

    /// Une ligne du journal : `[niveau] [zone]` puis `clé=valeur`. `nil` si le préfixe manque ou si une clé est répétée.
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
        return Line(level: String(tokens[1].dropFirst().dropLast()), zone: String(tokens[2].dropFirst().dropLast()), fields: fields)
    }

    /// Marqueurs distincts par source (identifiant brut, titre, nom de fichier, chemin, description, contenu).
    static let sentinels = ["IdentifiantSecret", "TitreSecret", "NomSecret", "CheminSecret", "DescriptionSecrete", "ContenuSecret"]
    static func leaks(in text: String) -> [String] { sentinels.filter { text.contains($0) } }

    /// Même contenu en **multiplicité** (liste triée, jamais un `Set` qui masquerait un doublon).
    static func same(_ got: [Line], _ want: [Line]) -> Bool { got.map(key).sorted() == want.map(key).sorted() }

    static func key(_ l: Line) -> String {
        "[\(l.level)] [\(l.zone)] " + l.fields.keys.sorted().map { "\($0)=\(l.fields[$0]!)" }.joined(separator: " ")
    }

    /// Attend la remise du parcours et les écritures (bornées), relit les octets réels et compare **toutes** les lignes,
    /// en multiplicité, à l'attendu. Vérifie l'absence de tentative de fin en trop et de sentinelles.
    /// `others` : les autres racines du même test (avant `journey`), chacune contrôlée de la même façon — barrière bornée
    /// qui interrompt avant lecture et compteur de fins rejetées (`othersExtra`, zéro par défaut).
    func assertJournal(_ journey: DiagnosticJourney, others: [DiagnosticJourney] = [], othersExtra: [Int]? = nil,
                       _ expected: [Line], extra: Int = 0, file: StaticString = #filePath, line: UInt = #line) throws {
        for (i, other) in others.enumerated() {
            guard other.flush() else { return XCTFail("remise d'une racine non finie à temps", file: file, line: line) }
            XCTAssertEqual(other.extraFinishes, othersExtra?[i] ?? 0, "tentatives de fin en trop (racine \(i))", file: file, line: line)
        }
        // Barrière bornée de la remise (le récepteur de test écrit de façon synchrone, sous verrou) : rien à guetter
        // ensuite. Échec avant la relecture si la barrière ne passe pas.
        guard journey.flush() else { return XCTFail("remise du parcours non finie à temps", file: file, line: line) }
        XCTAssertEqual(writes.failures, 0, file: file, line: line)
        XCTAssertEqual(journey.extraFinishes, extra, "tentatives de fin en trop", file: file, line: line)
        let bytes = try diagnostics.shareable().map { try Data(contentsOf: $0) }.reduce(Data(), +)
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertEqual(Self.leaks(in: text), [], "sentinelles écrites", file: file, line: line)
        var raw = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(raw.last, "", "journal terminé par une fin de ligne", file: file, line: line)
        raw.removeLast()
        XCTAssertFalse(raw.contains(""), "aucune ligne vide intérieure", file: file, line: line)
        XCTAssertEqual(writes.count, raw.count, "une écriture par ligne", file: file, line: line)
        let parsed = raw.map(Self.parse)
        XCTAssertFalse(parsed.contains { $0 == nil }, "ligne illisible ou à clé répétée", file: file, line: line)
        let got = parsed.compactMap { $0 }
        XCTAssertTrue(Self.same(got, expected), "journal ≠ attendu :\n\(got.map(Self.key).sorted().joined(separator: "\n"))",
                      file: file, line: line)
        // Pour **chaque** racine attendue : son début précède son unique fin (les replis indépendants restent libres).
        for op in Set(expected.compactMap { $0.fields["op"] }) {
            let mine = got.enumerated().filter { $0.element.fields["op"] == op }
            let begins = mine.filter { $0.element.fields["issue"] == "debut" }, ends = mine.filter { $0.element.fields["issue"] != "debut" }
            XCTAssertLessThanOrEqual(ends.count, 1, "une seule fin pour \(op)", file: file, line: line)
            if let b = begins.first, let e = ends.first { XCTAssertLessThan(b.offset, e.offset, "début avant fin pour \(op)", file: file, line: line) }
        }
    }

    func root(_ j: DiagnosticJourney, _ issue: String, step: String = "export", level: String = "info", cause: String? = nil) -> Line {
        var f = ["op": j.op.text, "étape": step, "issue": issue, "doc": doc]
        f["cause"] = cause
        if issue != "debut" { f["t"] = "0ms" }   // durée de l'horloge fixe ; absente du début et des replis
        return Line(level: level, zone: "export", fields: f)
    }
    func begin(_ j: DiagnosticJourney) -> Line { root(j, "debut") }
    func fallback(_ step: String, cause: DiagnosticCause, level: String = "erreur") -> Line {
        Line(level: level, zone: "export", fields: ["étape": step, "issue": "repli", "cause": cause.text, "doc": doc])
    }
    func cause(_ error: Error) -> DiagnosticCause { .from(error) }

    let cocoa = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError,
                        userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete", NSFilePathErrorKey: "/CheminSecret"])
    let url = URLError(.cancelled)
    let readFailure = NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete"])

    /// Imite le couple Cocoa d'annulation sans être une erreur attestée (règle A1) : ce n'est pas une annulation.
    struct Imitation: CustomNSError {
        static var errorDomain: String { NSCocoaErrorDomain }
        var errorCode: Int { NSUserCancelledError }
    }

    // MARK: - Cas nominaux

    /// 1. Valeurs rendues telles quelles (surlignages et notes de la plage, OCR le plus récent avec sa correction à la
    /// main), OCR indécodable retransmis à son niveau sans rien fermer ; la racine reste ouverte et la même racine est
    /// conclue par `ExportJourneyConclusion`.
    func testAnnotationsReadyKeepValuesAndForwardUndecodableOCR() throws {
        try seed()
        let j = journey()
        let undecodable = cause(try { () throws -> Error in
            do { _ = try JSONDecoder().decode(OCRPage.self, from: Data("ContenuSecret".utf8)); return CancellationError() } catch { return error }
        }())
        guard case .ready(let a) = ExportPreflight.annotations(journey: j, forward: forward, read: readAnnotations()) else {
            return XCTFail("lecture rendue")
        }
        XCTAssertEqual(a.highlights.map(\.text), ["surligné 1"])
        XCTAssertEqual(a.comments.map(\.body), ["note 1"])
        XCTAssertEqual(a.ocr[1]?.lines.map(\.text), ["récent"]); XCTAssertEqual(a.ocr[1]?.hasManualEdits, true)
        XCTAssertEqual(a.ink, [2: Data([7, 7, 7])], "octets d'encre de la plage, tels quels ; page 4 hors plage")
        // Racine encore ouverte : sur le disque, son début et le repli seulement, aucune fin.
        let partial = [begin(j), fallback("export_ocr_illisible", cause: undecodable)]
        try assertJournal(j, partial)
        ExportJourneyConclusion.decide(replaced: false, closed: false, error: nil, preparationFailed: false).close(j)
        try assertJournal(j, partial + [root(j, "succes")])
    }

    /// 2. Cartes du bon document et du bon modèle, dans l'ordre E3 ; aucune fermeture ici.
    func testCardsReadyKeepSelectionAndLeaveRootOpen() throws {
        let deck = try XCTUnwrap(try cards.decks().first?.id), model = try templateId
        let other = try XCTUnwrap(try cards.save(NoteTemplate(name: "Autre", fieldNames: ["Mot"], front: "{{Mot}}", back: "{{Mot}}", css: "")).id)
        try cards.add(StudyCard(deckId: deck, templateId: model, key: "図|ず", fields: ["Mot": "図"], sourceDocumentId: docId,
                                now: Date(timeIntervalSince1970: 200)))
        try cards.add(StudyCard(deckId: deck, templateId: other, key: "森|もり", fields: ["Mot": "森"], sourceDocumentId: docId,
                                now: Date(timeIntervalSince1970: 250)))
        try cards.add(StudyCard(deckId: deck, templateId: model, key: "川|かわ", fields: ["Mot": "川"], sourceDocumentId: docId,
                                now: Date(timeIntervalSince1970: 300)))
        try cards.add(StudyCard(deckId: deck, templateId: model, key: "絵|え", fields: ["Mot": "絵"], sourceDocumentId: "autre-document",
                                now: Date(timeIntervalSince1970: 350)))   // bon modèle, autre document : exclue
        let j = journey()
        let info = DiagnosticEvent(.info, .export, "export_cartes_sonde", outcome: .etape)
        let inner = try readCards()
        guard case .ready(let list) = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward, read: { capture in
            capture(info)   // synthétique, même récepteur : le tampon d'une liste prête est retransmis
            return try inner(capture)
        }) else { return XCTFail("liste prête") }
        XCTAssertEqual(list.map(\.key), ["川|かわ", "図|ず"], "bon document et bon modèle, plus récente d'abord")
        let partial = [begin(j), Line(level: "info", zone: "export", fields: ["étape": "export_cartes_sonde", "issue": "etape"])]
        try assertJournal(j, partial)   // racine encore ouverte : aucune fin écrite
        ExportJourneyConclusion.succeeded.close(j)
        try assertJournal(j, partial + [root(j, "succes")])
    }

    // MARK: - Refus

    /// 3. Pas de modèle : aucune lecture, refus, écran « Aucun modèle de carte. ».
    func testNoTemplateRefusesWithoutReading() throws {
        let j = journey(), calls = Calls()
        guard case .refusedNoTemplate = ExportPreflight.cards(journey: j, hasTemplate: false, forward: forward,
                                                              read: try readCards(calls: calls)) else { return XCTFail() }
        XCTAssertEqual(calls.all, [], "lecture des cartes non appelée")
        try assertJournal(j, [begin(j), root(j, "refus", step: "export_refus_modele")])
    }

    /// 4. Liste vide : refus, écran « Aucune carte créée » ; un événement capté est retransmis à son niveau.
    func testEmptyListRefusesAndForwardsCaptured() throws {
        let j = journey()
        let info = DiagnosticEvent(.info, .export, "export_cartes_sonde", outcome: .repli, cause: .lecture)
        let inner = try readCards()
        guard case .refusedNoCard = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward, read: { capture in
            capture(info)   // synthétique, même récepteur (branche inatteignable par E3)
            return try inner(capture)
        }) else { return XCTFail() }
        try assertJournal(j, [begin(j), root(j, "refus", step: "export_refus_aucune_carte"),
                              Line(level: "info", zone: "export", fields: ["étape": "export_cartes_sonde", "issue": "repli", "cause": "lecture"])])
    }

    // MARK: - Arrêts

    /// 5. Panne de chacune des 4 lectures obligatoires des annotations : issue = repli transféré, une seule ligne ;
    /// écran `.stopped` (message gardé).
    func testAnnotationReadFailuresTransferTheFallback() throws {
        let steps: [(String, (inout ExportReads.AnnotationSources, Error) -> Void)] = [
            ("export_surlignages_lecture", { s, e in s.highlights = { _, _ in throw e } }),
            ("export_notes_lecture", { s, e in s.comments = { _, _ in throw e } }),
            ("export_encre_lecture", { s, e in s.ink = { _, _, _ in throw e } }),
            ("export_ocr_lecture", { s, e in s.ocr = { _, _ in throw e } }),
        ]
        var expected: [Line] = []
        var roots: [DiagnosticJourney] = []
        for (step, inject) in steps {
            var s = ExportReads.AnnotationSources(); inject(&s, readFailure)
            let j = journey(); roots.append(j)
            guard case .stopped = ExportPreflight.annotations(journey: j, forward: forward, read: readAnnotations(s)) else {
                return XCTFail(step)
            }
            expected += [begin(j), root(j, "erreur", step: step, level: "erreur", cause: cause(readFailure).text)]
        }
        try assertJournal(roots.last!, others: Array(roots.dropLast()), expected)
    }

    func testCardReadFailureTransfersTheFallback() throws {
        let j = journey()
        let failure = readFailure
        guard case .stopped = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward,
                                                    read: try readCards({ _ in throw failure })) else { return XCTFail() }
        try assertJournal(j, [begin(j), root(j, "erreur", step: "export_cartes_lecture", level: "erreur", cause: cause(failure).text)])
    }

    /// 6. `CancellationError` levée : `annule export` sans cause, écran silencieux ; replis déjà captés retransmis, même
    /// un repli indépendant à cause d'annulation (non consommé).
    func testThrownSwiftCancellationIsSilentAndForwardsEverything() throws {
        // Replis synthétiques **à étape bloquante** et cause d'annulation, captés avant l'annulation levée : la priorité
        // de l'annulation levée interdit de les consommer.
        let independent = DiagnosticEvent.fallback("export_notes_lecture", zone: .export, error: cocoa, ref: DiagnosticCenter.shared.ref(docId))
        let independentCard = DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: cocoa, ref: DiagnosticCenter.shared.ref(docId))
        var s = ExportReads.AnnotationSources(); s.comments = { _, _ in throw CancellationError() }
        let inner = readAnnotations(s)
        let j = journey()
        guard case .silent = ExportPreflight.annotations(journey: j, forward: forward, read: { capture in
            capture(independent); return try inner(capture)
        }) else { return XCTFail() }
        let k = journey()
        let innerCards = try readCards({ _ in throw CancellationError() })
        guard case .silent = ExportPreflight.cards(journey: k, hasTemplate: true, forward: forward, read: { capture in
            capture(independentCard); return try innerCards(capture)
        }) else { return XCTFail() }
        try assertJournal(k, others: [j], [begin(j), root(j, "annule"), fallback("export_notes_lecture", cause: cause(cocoa)),
                              begin(k), root(k, "annule"), fallback("export_cartes_lecture", cause: cause(cocoa))])
    }

    /// 7. Annulation Cocoa et URL **captées**, chaque lecteur : `annule export` sans cause, repli consommé (absent du
    /// disque), **écran `.stopped`** : le message est gardé (décision de NOxygen59 du 01/12/2026).
    func testCapturedCocoaAndURLCancellationKeepTheScreenMessage() throws {
        var expected: [Line] = []
        var roots: [DiagnosticJourney] = []
        for error in [cocoa as Error, url] {
            var s = ExportReads.AnnotationSources(); s.highlights = { _, _ in throw error }
            let j = journey(); roots.append(j)
            guard case .stopped = ExportPreflight.annotations(journey: j, forward: forward, read: readAnnotations(s)) else {
                return XCTFail("annotations \(error)")
            }
            let k = journey(); roots.append(k)
            guard case .stopped = ExportPreflight.cards(journey: k, hasTemplate: true, forward: forward,
                                                        read: try readCards({ _ in throw error })) else { return XCTFail("cartes \(error)") }
            expected += [begin(j), root(j, "annule"), begin(k), root(k, "annule")]
        }
        try assertJournal(roots.last!, others: Array(roots.dropLast()), expected)
    }

    /// 8. Une erreur qui imite le couple Cocoa d'annulation n'en est pas une : `erreur` transférée, message affiché.
    func testImitationOfCocoaCancellationIsAnError() throws {
        var s = ExportReads.AnnotationSources(); s.highlights = { _, _ in throw Imitation() }
        let j = journey()
        guard case .stopped = ExportPreflight.annotations(journey: j, forward: forward, read: readAnnotations(s)) else { return XCTFail() }
        XCTAssertFalse(cause(Imitation()).isCancellation)
        try assertJournal(j, [begin(j), root(j, "erreur", step: "export_surlignages_lecture", level: "erreur",
                                             cause: cause(Imitation()).text)])
    }

    /// Une annulation reconnue dans le **décodage** d'un OCR (non bloquant) n'annule rien : `.ready`, repli retransmis
    /// à son niveau ; le filtre dédié le plafonne sans empêcher la lecture.
    func testCancellationInUndecodableOCRDoesNotCancelTheExport() throws {
        try seed()
        var s = ExportReads.AnnotationSources(); s.decode = { [cocoa] _ in throw cocoa }
        let filter = DiagnosticOnceFilter()
        let j = journey(), k = journey()
        for root in [j, k] {
            guard case .ready = ExportPreflight.annotations(journey: root, forward: forward, read: readAnnotations(s, filter: filter)) else {
                return XCTFail("lecture rendue")
            }
        }
        ExportJourneyConclusion.succeeded.close(j); ExportJourneyConclusion.succeeded.close(k)
        try assertJournal(k, others: [j], [begin(j), root(j, "succes"), begin(k), root(k, "succes"),
                              fallback("export_ocr_illisible", cause: cause(cocoa))])
    }

    /// 9. Dernier capté non transférable (`info` à étape bloquante), avec et sans erreur levée : clôture à l'étape de
    /// lecture ; l'`info` reste `info` en mode détaillé et disparaît hors détail (mode manuel éteint, aucune fenêtre
    /// automatique), sans supprimer la vraie panne.
    func testNonTransferableLastEventClosesOnReadStepInDetail() throws { try nonTransferable(detailed: true) }
    func testNonTransferableLastEventClosesOnReadStepOutsideDetail() throws { try nonTransferable(detailed: false) }

    /// Un montage propre par mode (setUp de XCTest) : centre neuf, aucune fenêtre automatique.
    func nonTransferable(detailed: Bool) throws {
        let info = DiagnosticEvent(.info, .export, "export_cartes_lecture", outcome: .repli, cause: .lecture)
        center.setDetailed(detailed)
        let j = journey()
        guard case .stopped = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward, read: { (capture: @escaping ExportPreflight.Capture) -> [StudyCard]? in
            capture(info); return nil   // adaptateur de test : `nil` sans repli causal (impossible avec le vrai E3)
        }) else { return XCTFail() }
        let k = journey()
        guard case .silent = ExportPreflight.cards(journey: k, hasTemplate: true, forward: forward, read: { [readFailure] (capture: @escaping ExportPreflight.Capture) -> [StudyCard]? in
            capture(info); throw readFailure   // erreur non-annulation levée : écran silencieux comme avant, journal vrai
        }) else { return XCTFail() }
        let infoLine = Line(level: "info", zone: "export", fields: ["étape": "export_cartes_lecture", "issue": "repli", "cause": "lecture"])
        var expected = [root(j, "erreur", step: "export_cartes_lecture", level: "erreur", cause: "lecture"),
                        root(k, "erreur", step: "export_cartes_lecture", level: "erreur", cause: cause(readFailure).text)]
        if detailed { expected += [begin(j), begin(k), infoLine, infoLine] }
        try assertJournal(k, others: [j], expected)
    }

    /// Consommation d'un causal **au milieu d'autres** événements : seule la ligne causale disparaît, la sonde captée
    /// avant la vraie panne E3 reste écrite (transfert réussi et annulation captée réussie).
    func testOnlyTheCausalFallbackIsConsumed() throws {
        let probe = DiagnosticEvent(.info, .export, "export_sonde_voisine", outcome: .etape)
        let probeLine = Line(level: "info", zone: "export", fields: ["étape": "export_sonde_voisine", "issue": "etape"])
        var expected: [Line] = []
        var roots: [DiagnosticJourney] = []
        for (error, end) in [(readFailure as Error, "erreur"), (cocoa, "annule")] {
            var s = ExportReads.AnnotationSources(); s.comments = { _, _ in throw error }
            let inner = readAnnotations(s)
            let j = journey(); roots.append(j)
            guard case .stopped = ExportPreflight.annotations(journey: j, forward: forward, read: { capture in
                capture(probe); return try inner(capture)   // sonde synthétique, même récepteur, avant la vraie panne
            }) else { return XCTFail() }
            expected += [begin(j), probeLine, end == "erreur"
                ? root(j, "erreur", step: "export_notes_lecture", level: "erreur", cause: cause(error).text)
                : root(j, "annule")]
        }
        try assertJournal(roots[1], others: [roots[0]], expected)
    }

    /// Le dernier capté à étape bloquante, niveau `erreur`, cause non vide mais issue `etape` (pas un repli) n'est pas
    /// causal : il reste écrit et une vraie fin est réservée à l'étape de lecture.
    func testNonFallbackOutcomeIsNotCausal() throws {
        let step = DiagnosticEvent(.erreur, .export, "export_cartes_lecture", outcome: .etape, cause: .lecture)
        let j = journey()
        guard case .stopped = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward, read: { (capture: @escaping ExportPreflight.Capture) -> [StudyCard]? in
            capture(step); return nil   // synthétique, même récepteur
        }) else { return XCTFail() }
        try assertJournal(j, [begin(j), root(j, "erreur", step: "export_cartes_lecture", level: "erreur", cause: "lecture"),
                              Line(level: "erreur", zone: "export", fields: ["étape": "export_cartes_lecture", "issue": "etape", "cause": "lecture"])])
    }

    /// 10. Un repli `erreur` à étape **non** bloquante, dernier capté, n'est jamais promu ; un repli bloquant plus ancien
    /// non plus : clôture à l'étape de lecture, les deux retransmis.
    func testNonCausalFallbackIsNeverPromoted() throws {
        let older = DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: readFailure, ref: DiagnosticCenter.shared.ref(docId))
        let last = DiagnosticEvent.fallback("export_cartes_autre", zone: .export, error: readFailure, ref: DiagnosticCenter.shared.ref(docId))
        let j = journey()
        guard case .stopped = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward, read: { (capture: @escaping ExportPreflight.Capture) -> [StudyCard]? in
            capture(older); capture(last); return nil
        }) else { return XCTFail() }
        try assertJournal(j, [begin(j), root(j, "erreur", step: "export_cartes_lecture", level: "erreur", cause: "lecture"),
                              fallback("export_cartes_lecture", cause: cause(readFailure)),
                              fallback("export_cartes_autre", cause: cause(readFailure))])
    }

    /// 11. Racine déjà fermée : ni le transfert ni l'annulation captée ne consomment le repli, aucune autre fin n'est
    /// tentée (une seule tentative rejetée).
    func testRefusedReservationForwardsTheCausalFallback() throws {
        let j = journey(); j.cancel("export_ferme")
        guard case .stopped = ExportPreflight.cards(journey: j, hasTemplate: true, forward: forward,
                                                    read: try readCards({ [readFailure] _ in throw readFailure })) else { return XCTFail() }
        let k = journey(); k.cancel("export_ferme")
        var s = ExportReads.AnnotationSources(); s.highlights = { [cocoa] _, _ in throw cocoa }
        guard case .stopped = ExportPreflight.annotations(journey: k, forward: forward, read: readAnnotations(s)) else { return XCTFail() }
        try assertJournal(k, others: [j], othersExtra: [1], [begin(j), root(j, "annule", step: "export_ferme"), fallback("export_cartes_lecture", cause: cause(readFailure)),
                              begin(k), root(k, "annule", step: "export_ferme"), fallback("export_surlignages_lecture", cause: cause(cocoa))],
                          extra: 1)
    }

    // MARK: - Auto-contrôle du comparateur

    func testJournalParserRejectsDefects() {
        XCTAssertNil(Self.parse("\(Self.stamp) [info] [export] op=1 issue=debut issue=succes"), "clé répétée")
        XCTAssertNil(Self.parse("\(Self.stamp) op=1 issue=succes"), "sans niveau ni zone")
        XCTAssertNil(Self.parse("\(Self.stamp) [info] [export] parasite"), "jeton sans valeur")
        XCTAssertNil(Self.parse("2026-12-01T00:00:00.000Z [info] [export] issue=debut"), "horodatage autre que l'horloge fixe")
        XCTAssertNil(Self.parse("\(Self.stamp) [info] [export]  issue=debut"), "espace double")
        let withT = Self.parse("\(Self.stamp) [erreur] [export] étape=x issue=repli t=5ms")!
        XCTAssertFalse(Self.same([withT], [Self.parse("\(Self.stamp) [erreur] [export] étape=x issue=repli")!]), "durée parasite distinguée")
        XCTAssertFalse(Self.same([withT, withT], [withT]), "ligne parasite distinguée")
        let a = Self.parse("\(Self.stamp) [erreur] [export] étape=x issue=repli")!, b = Self.parse("\(Self.stamp) [info] [export] étape=x issue=repli")!
        XCTAssertNotEqual(Self.key(a), Self.key(b), "niveau distingué")
        XCTAssertNotEqual(Self.key(a), Self.key(Self.parse("\(Self.stamp) [erreur] [import] étape=x issue=repli")!), "zone distinguée")
        XCTAssertFalse(Self.same([a], [a, a]), "doublon distingué")
        XCTAssertFalse(Self.same([a, b], [a, a]), "remplacement distingué")
        XCTAssertTrue(Self.same([a, b], [b, a]), "ordre libre")
        for marker in ["doc-IdentifiantSecret", "TitreSecret", "NomSecret.pdf", "/CheminSecret", "DescriptionSecrete", "ContenuSecret"] {
            XCTAssertFalse(Self.leaks(in: "x \(marker) y").isEmpty, "sentinelle \(marker) cherchée")
        }
    }
}

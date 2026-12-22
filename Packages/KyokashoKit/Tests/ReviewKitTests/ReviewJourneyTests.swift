// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import GRDB
@testable import ReviewKit
import XCTest

/// E4 lot L5 (`E4-L5-CONTRAT.md`) : les **mêmes** fonctions que l'app sur une vraie base jetable, vrai parcours, vrai
/// centre relié à un vrai journal jetable. Scénarios séquentiels, chaque racine attendue avant la suivante : les lignes des
/// racines, puis les lignes E3 (sans `op`, sans ordre garanti avec elles), sont comparées octet pour octet à des littéraux.
final class ReviewJourneyTests: XCTestCase {
    /// Récepteur : état synchronisé, indépendant de la survie du cas de test (la remise est asynchrone).
    private final class Journal: @unchecked Sendable {
        let store: DiagnosticStore
        private let lock = NSLock(); private var failed = 0
        init(_ store: DiagnosticStore) { self.store = store }
        var failures: Int { lock.withLock { failed } }
        func append(_ e: DiagnosticEvent) {
            lock.withLock {
                let line = DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
                if !store.appendJournal(line + "\n") { failed += 1 }
            }
        }
    }
    private struct Stuck: Error {}

    private var folders: [URL] = []
    private var store: ReviewStore!
    private var journal: Journal!
    private var center: DiagnosticCenter!
    private var made: [DiagnosticJourney] = []
    /// Appelé à l'ouverture de chaque racine (état de la base avant l'opération).
    private var onOpen: () -> Void = {}
    /// Nombre de racines déjà ouvertes à chaque repli E3 émis par l'écriture d'une carte.
    private var rootsAtFallback: [Int] = []
    private let docId = "doc-IdentifiantSecret-fixe"
    /// Référence de `docId` avec le sel 1 du centre du test, recalculée hors Swift (FNV-1a 64 bits).
    private let doc = "u9h9sj"
    private let sentinels = ["IdentifiantSecret", "doc-Id", "秘密", "ひみつ", "PhraseSecrete", "PaquetSecret", "kyokasho-", ".jpg",
                             ".mp3", "DescriptionSecrete", "Kyokasho.Cartes", "/"]

    private func temporary(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("l5-\(name)-\(UUID().uuidString)")
        folders.append(url)
        return url
    }

    override func setUpWithError() throws {
        store = try ReviewStore.open(directory: temporary("cartes"))
        let folder = temporary("journal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        journal = Journal(DiagnosticStore(folder: folder))
        XCTAssertEqual(journal.store.migrate(storedRevision: 0) { _ in }, .ready)
        center = DiagnosticCenter()
        _ = center.install(sink: { [journal = journal!] in journal.append($0) }, salt: 1)
        center.setDetailed(true)
    }

    override func tearDown() {
        if let store { chmod(store.mediaRoot.path, 0o755) }
        for url in folders { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Aides

    private var make: ReviewJourney.Make {
        { [unowned self] zone, step, documentId in
            self.onOpen()
            let center = self.center!
            let j = DiagnosticJourney(zone, step, ref: documentId.map { center.ref($0) }, report: { e, l in center.emit(l, e) },
                                      wants: { center.wants($0) }, now: { 0 }, memory: { nil })
            self.made.append(j)
            return j
        }
    }

    /// Attend la remise de toutes les racines ; arrête le test si elle ne finit pas.
    private func settle(file: StaticString = #filePath, line: UInt = #line) throws {
        for (i, j) in made.enumerated() where !j.flush() {
            XCTFail("remise de la racine \(i) non finie", file: file, line: line)
            throw Stuck()
        }
    }

    /// `expected` : lignes des racines (`#n` = `op` de la n-ième) ; `fallbacks` : lignes E3, sans `op`.
    private func assertJournal(roots: Int, _ expected: [String], fallbacks: [String] = [], file: StaticString = #filePath,
                               line: UInt = #line) throws {
        XCTAssertEqual(made.count, roots, "nombre de racines", file: file, line: line)
        guard made.count == roots else { return }
        try settle(file: file, line: line)
        for (i, j) in made.enumerated() {
            XCTAssertNil(j.parent, "racine \(i) sans parent", file: file, line: line)
            XCTAssertTrue(j.isClosed, "issue réservée (racine \(i))", file: file, line: line)
            XCTAssertEqual(j.extraFinishes, 0, "fin en trop (racine \(i))", file: file, line: line)
        }
        XCTAssertEqual(journal.failures, 0, "écritures du journal", file: file, line: line)
        let data = try Data(contentsOf: journal.store.journal)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8), file: file, line: line)
        XCTAssertTrue(Data(text.utf8) == data, "décodage UTF-8 sans perte : le texte comparé est exactement les octets relus", file: file, line: line)
        XCTAssertEqual(sentinels.filter { text.contains($0) }, [], "sentinelles écrites", file: file, line: line)
        // Chaque morceau garde sa fin de ligne : les deux groupes couvrent exactement tous les octets relus.
        var pieces: [String] = [], rest = Substring(text)
        while !rest.isEmpty {
            let end = rest.firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex
            pieces.append(String(rest[..<end])); rest = rest[end...]
        }
        func literal(_ raw: String) -> String {
            made.enumerated().reduce("1970-01-01T00:00:00.000Z " + raw) {
                $0.replacingOccurrences(of: "op=#\($1.offset) ", with: "op=\($1.element.op.text) ")
            } + "\n"
        }
        func same(_ got: [String], _ want: [String], _ what: String) {
            XCTAssertTrue(Data(got.joined().utf8) == Data(want.map(literal).joined().utf8),
                          "\(what) ≠ attendu. Relu :\n\(got.joined())Attendu :\n\(want.map(literal).joined())", file: file, line: line)
        }
        same(pieces.filter { $0.contains(" op=") }, expected, "racines")
        same(pieces.filter { !$0.contains(" op=") }, fallbacks, "replis E3")
    }

    private func execute(_ sql: String) throws { try store.writer.write { try $0.execute(sql: sql) } }
    private func refuse(_ event: String, on table: String, when: String = "1") throws {
        try execute("CREATE TRIGGER refus BEFORE \(event) ON \(table) WHEN \(when) BEGIN SELECT RAISE(ABORT, 'DescriptionSecrete'); END")
    }
    /// Toutes les colonnes de toutes les lignes ; par défaut cartes et historique.
    private func rows(_ s: ReviewStore, _ tables: [String] = ["card", "reviewLog"]) throws -> [[Row]] {
        try s.writer.read { db in try tables.map { try Row.fetchAll(db, sql: "SELECT * FROM \($0) ORDER BY id") } }
    }
    /// Les quatre tables du magasin (lots d'une page).
    private let allTables = ["card", "reviewLog", "deck", "noteTemplate"]
    private func caught(_ body: () throws -> Void) throws -> DatabaseError {
        do { try body() } catch { return try XCTUnwrap(error as? DatabaseError) }
        XCTFail("panne SQLite attendue")
        throw Stuck()
    }
    /// Même panne : code étendu, message et requête identiques à ceux de l'appel direct.
    private func assertSame(_ a: DatabaseError, _ b: DatabaseError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual([a.extendedResultCode.rawValue, b.extendedResultCode.rawValue], [1811, 1811], file: file, line: line)
        XCTAssertEqual(a.message, b.message, file: file, line: line)
        XCTAssertEqual(a.sql, b.sql, file: file, line: line)
    }
    private var deckId: Int64 { get throws { try XCTUnwrap(try store.decks().first?.id) } }
    private var templateId: Int64 { get throws { try XCTUnwrap(try store.templates().first?.id) } }

    private func write(deck: Int64?, image: Data? = nil, audio: (Data, String)? = nil, documentId: String? = nil,
                       template: Int64?? = nil, insert: ((StudyCard) throws -> StudyCard)? = nil) throws -> ReviewCardWriter.Outcome {
        let center = self.center!
        return ReviewCardWriter.write(store: store, key: "秘密|ひみつ", makeFields: { ["Mot": "秘密", "Phrase": "PhraseSecrete"] },
                                      deckId: deck, templateId: try template ?? templateId, image: image, audio: audio,
                                      tags: ["kyokasho"], documentId: documentId, page: 2, report: {
                                          self.rootsAtFallback.append(self.made.count); center.emit(.erreur, $0)
                                      },
                                      insert: insert, make: make)
    }
    private func storedFields() throws -> [String: String] { try XCTUnwrap(try store.card(key: "秘密|ひみつ")).fields }
    private func studyCard(_ key: String = "秘密|ひみつ") throws -> StudyCard {
        StudyCard(deckId: try deckId, templateId: try templateId, key: key, fields: ["Mot": "秘密"])
    }

    // MARK: - Carte du dictionnaire

    func testAddedCardThenDuplicate() throws {
        guard case .added = try write(deck: deckId, image: Data("img".utf8), documentId: docId) else { return XCTFail("ajout attendu") }
        XCTAssertNotNil(try storedFields()["Image"]); XCTAssertNil(try storedFields()["Audio"])
        try settle()
        XCTAssertEqual(try write(deck: deckId, documentId: docId), .duplicate)
        XCTAssertEqual(try store.cards().count, 1, "doublon : aucune écriture")
        try assertJournal(roots: 2, [
            "[info] [cartes] op=#0 étape=carte_ajout issue=debut doc=\(doc)",
            "[info] [cartes] op=#0 étape=carte_ajout issue=succes t=0ms doc=\(doc) image=1 audio=0",
            "[info] [cartes] op=#1 étape=carte_ajout issue=debut doc=\(doc)",
            "[info] [cartes] op=#1 étape=carte_ajout issue=refus cause=doublon t=0ms doc=\(doc)",
        ])
    }

    func testAudioCountWithoutDocument() throws {
        guard case .added = try write(deck: deckId, audio: (Data("son".utf8), "mp3")) else { return XCTFail("ajout attendu") }
        XCTAssertNil(try storedFields()["Image"]); XCTAssertNotNil(try storedFields()["Audio"])
        try assertJournal(roots: 1, ["[info] [cartes] op=#0 étape=carte_ajout issue=debut",
                                     "[info] [cartes] op=#0 étape=carte_ajout issue=succes t=0ms image=0 audio=1"])
    }

    /// Les comptes viennent de la carte **rendue** par l'insertion ; la racine est ouverte avant elle.
    func testCountsComeFromTheInsertedCardAndTheRootOpensFirst() throws {
        var rootsAtInsert = -1
        guard case .added = try write(deck: deckId, image: Data("img".utf8), audio: (Data("son".utf8), "mp3"), insert: { card in
            rootsAtInsert = self.made.count
            var c = card; c.fields["Image"] = nil; c.fields["Audio"] = nil
            return try self.store.add(c)
        }) else { return XCTFail("ajout attendu") }
        XCTAssertEqual(rootsAtInsert, 1, "racine ouverte avant l'insertion")
        try assertJournal(roots: 1, ["[info] [cartes] op=#0 étape=carte_ajout issue=debut",
                                     "[info] [cartes] op=#0 étape=carte_ajout issue=succes t=0ms image=0 audio=0"])
    }

    /// Paquet seul manquant, modèle seul manquant, les deux.
    func testMissingDeckOrTemplateIsARefusal() throws {
        let deck = try deckId, template = try templateId
        for (d, m) in [(nil, template), (deck, nil), (nil, nil)] as [(Int64?, Int64?)] {
            XCTAssertEqual(try write(deck: d, template: .some(m)), .noDeckOrTemplate)
            try settle()
        }
        XCTAssertEqual(try store.cards().count, 0)
        try assertJournal(roots: 3, (0..<3).flatMap { ["[info] [cartes] op=#\($0) étape=carte_ajout issue=debut",
                                                       "[info] [cartes] op=#\($0) étape=carte_ajout_sans_paquet issue=refus t=0ms"] })
    }

    /// Médias refusés par le disque : replis E3 (sans `op`), carte ajoutée, comptes à 0.
    func testMediaFallbacksStayIndependentAndCountsAreZero() throws {
        XCTAssertEqual(chmod(store.mediaRoot.path, 0o500), 0)
        guard case .added = try write(deck: deckId, image: Data("img".utf8), audio: (Data("son".utf8), "mp3"), documentId: docId)
        else { return XCTFail("ajout attendu") }
        XCTAssertNil(try storedFields()["Image"]); XCTAssertNil(try storedFields()["Audio"])
        try assertJournal(roots: 1, ["[info] [cartes] op=#0 étape=carte_ajout issue=debut doc=\(doc)",
                                     "[info] [cartes] op=#0 étape=carte_ajout issue=succes t=0ms doc=\(doc) image=0 audio=0"],
                          fallbacks: ["[erreur] [cartes] étape=cartes_media_image_non_enregistre issue=repli cause=NSCocoaErrorDomain#513",
                                      "[erreur] [cartes] étape=cartes_media_audio_non_enregistre issue=repli cause=NSCocoaErrorDomain#513"])
    }

    /// Écriture réellement refusée par SQLite : une seule ligne d'erreur, l'issue (plus de repli E3 en double).
    func testCardWriteFailureIsTheOnlyErrorLine() throws {
        try refuse("INSERT", on: "card")
        XCTAssertEqual(try write(deck: deckId, documentId: docId), .writeFailed)
        XCTAssertEqual(try store.cards().count, 0)
        try assertJournal(roots: 1, [
            "[info] [cartes] op=#0 étape=carte_ajout issue=debut doc=\(doc)",
            "[erreur] [cartes] op=#0 étape=cartes_ajout_echec issue=erreur cause=GRDB.DatabaseError#1811 t=0ms doc=\(doc)",
        ])
    }

    /// Doublon illisible puis écriture en panne : repli indépendant **et** issue ; la panne de lecture n'est pas un doublon.
    /// Le repli est émis par la recherche de doublon elle-même : la racine est donc ouverte **avant** cette lecture.
    func testUnreadableDuplicateThenFailedWriteKeepsBothLines() throws {
        let deck = try deckId, template = try templateId
        try execute("ALTER TABLE card RENAME TO card_cache")
        XCTAssertEqual(try write(deck: deck, template: template), .writeFailed)
        XCTAssertEqual(rootsAtFallback, [1], "racine ouverte avant la recherche de doublon")
        try assertJournal(roots: 1, ["[info] [cartes] op=#0 étape=carte_ajout issue=debut",
                                     "[erreur] [cartes] op=#0 étape=cartes_ajout_echec issue=erreur cause=GRDB.DatabaseError#1 t=0ms"],
                          fallbacks: ["[erreur] [cartes] étape=cartes_doublon_lecture_ajout issue=repli cause=GRDB.DatabaseError#1"])
    }

    func testCancelledInsertHasNoCause() throws {
        for error in [CancellationError(), CocoaError(.userCancelled), URLError(.cancelled)] as [Error] {
            XCTAssertEqual(try write(deck: deckId, insert: { _ in throw error }), .writeFailed)
            try settle()
        }
        try assertJournal(roots: 3, (0..<3).flatMap { ["[info] [cartes] op=#\($0) étape=carte_ajout issue=debut",
                                                       "[info] [cartes] op=#\($0) étape=cartes_ajout_echec issue=annule t=0ms"] })
    }

    // MARK: - Lot d'une page

    private func begin(_ i: Int) -> String { "[info] [cartes] op=#\(i) étape=cartes_page issue=debut doc=\(doc)" }
    private func failed(_ i: Int, _ cause: String) -> String {
        "[erreur] [cartes] op=#\(i) étape=cartes_page issue=erreur cause=\(cause) t=0ms doc=\(doc)"
    }

    /// Même enchaînement que `PageCardsView.add`, avec la vraie écriture du lot.
    private func addPage(_ cards: [StudyCard]) throws {
        let journey = ReviewJourney.page(documentId: docId, make: make)
        do { ReviewJourney.pageAdded(journey, requested: cards.count, added: try store.addMissing(cards)) } catch {
            ReviewJourney.pageFailed(journey, error)
        }
        try settle()
    }

    /// Lot avec un doublon interne, même lot (tout doublon), lot vide, puis lot refusé **après** une première insertion :
    /// rien du lot refusé ne reste, et l'issue porte la cause sans compte.
    func testPageBatchesWithTheRealStore() throws {
        let batch = try ["一|いち", "二|に", "一|いち"].map(studyCard)
        try addPage(batch)
        XCTAssertEqual(try store.cards().map(\.key).sorted(), ["一|いち", "二|に"].sorted())
        let before = try rows(store, allTables)
        try addPage(batch)
        XCTAssertEqual(try rows(store, allTables), before, "tout doublon : aucune ligne modifiée")
        try addPage([])
        XCTAssertEqual(try rows(store, allTables), before, "lot vide : aucune ligne modifiée")
        try refuse("INSERT", on: "card", when: "NEW.key = '四|よん' AND (SELECT COUNT(*) FROM card WHERE key = '三|さん') = 1")
        try addPage(try ["三|さん", "四|よん"].map(studyCard))
        XCTAssertEqual(try rows(store, allTables), before, "lot atomique : la première insertion est annulée aussi")
        func added(_ i: Int, _ requested: Int, _ n: Int) -> String {
            "[info] [cartes] op=#\(i) étape=cartes_page issue=succes t=0ms doc=\(doc) demandees=\(requested) ajoutees=\(n)"
        }
        try assertJournal(roots: 4, [begin(0), added(0, 3, 2), begin(1), added(1, 3, 0), begin(2), added(2, 0, 0),
                                     begin(3), failed(3, "GRDB.DatabaseError#1811")])
    }

    /// Imite le couple du refus sans être un `NSError` : rendue par l'identité de son type, pas par `autre#1`.
    struct Imitation: CustomNSError {
        static var errorDomain: String { "Kyokasho.Cartes" }
        var errorCode: Int { 1 }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: "DescriptionSecrete"] }
    }

    /// Classement : seul le couple exact porté par un vrai `NSError` est un refus.
    func testPageFailureClassification() throws {
        final class Sub: NSError, @unchecked Sendable {}
        let refusal = NSError(domain: "Kyokasho.Cartes", code: 1, userInfo: [NSLocalizedDescriptionKey: "PaquetSecret"])
        for error in [refusal, NSError(domain: "Kyokasho.Cartes", code: 2), NSError(domain: "Autre", code: 1),
                      Sub(domain: "Kyokasho.Cartes", code: 1), Imitation(), CancellationError()] as [Error] {
            ReviewJourney.pageFailed(ReviewJourney.page(documentId: docId, make: make), error)
            try settle()
        }
        try assertJournal(roots: 6, [
            begin(0), "[info] [cartes] op=#0 étape=cartes_page_sans_paquet issue=refus t=0ms doc=\(doc)",
            begin(1), failed(1, "autre#2"), begin(2), failed(2, "autre#1"), begin(3), failed(3, "autre#1"),
            begin(4), failed(4, "ReviewKitTests.ReviewJourneyTests.Imitation#1"), begin(5), "[info] [cartes] op=#5 étape=cartes_page issue=annule t=0ms doc=\(doc)",
        ])
    }

    // MARK: - Révision

    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private var settings: ReviewSettings { var s = ReviewSettings(); s.fuzz = false; return s }

    /// Réponse puis retour : **toutes** les colonnes des cartes et de l'historique égales à celles des appels directs
    /// d'avant L5, faits sur une seconde base partie de la même carte.
    func testAnswerThenUndoWriteTheSameRowsAsTheDirectCalls() throws {
        let direct = try ReviewStore.open(directory: temporary("directe"))
        let blank = try studyCard(), before = try store.add(blank), twin = try direct.add(blank)
        XCTAssertEqual(try rows(store), try rows(direct), "même départ")
        let start = try rows(store)
        var historyAtOpen: [Int] = []
        defer { onOpen = {} }
        onOpen = { historyAtOpen.append((try? self.rows(self.store)[1].count) ?? -1) }

        let (updated, log) = try ReviewScheduler(settings: settings).review(twin, grade: .good, now: now, duration: 4)
        let directSaved = try direct.record(updated, log: log)
        let saved = try ReviewJourney.answer(before, grade: .good, settings: settings, store: store, now: now, duration: 4, make: make)
        XCTAssertEqual(saved.id, directSaved.id)
        XCTAssertEqual(try rows(store), try rows(direct), "réponse : mêmes lignes")
        XCTAssertNotEqual(try rows(store), start, "la réponse a bien écrit")
        try settle()

        try direct.undo(restoring: twin, logId: try XCTUnwrap(directSaved.id))
        try ReviewJourney.undo(restoring: before, logId: try XCTUnwrap(saved.id), store: store, make: make)
        XCTAssertEqual(try rows(store), try rows(direct), "retour : mêmes lignes")
        XCTAssertEqual(try rows(store), start, "retour à l'état d'avant")
        XCTAssertEqual(historyAtOpen, [0, 1], "racines ouvertes avant l'écriture et avant le retour")
        try assertJournal(roots: 2, ["[info] [revision] op=#0 étape=revision_reponse issue=debut",
                                     "[info] [revision] op=#0 étape=revision_reponse issue=succes t=0ms",
                                     "[info] [revision] op=#1 étape=revision_retour issue=debut",
                                     "[info] [revision] op=#1 étape=revision_retour issue=succes t=0ms"])
    }

    /// Carte modifiée, doublon refusé, suppression en panne puis réussie : une issue chacune, jamais le mot.
    func testEditAndDeleteHaveOneOutcomeEach() throws {
        var card = try store.add(try studyCard())
        var other = try studyCard()
        other.key = "autre|autre"
        other.fields = ["Mot": "autre", "Lecture": "autre"]
        try store.add(other)
        card.fields["Sens"] = "PhraseSecrete"
        XCTAssertEqual(try ReviewJourney.edit(card, store: store, make: make).fields["Sens"], "PhraseSecrete")
        try settle()
        var twin = card
        twin.fields["Mot"] = "autre"
        twin.fields["Lecture"] = "autre"
        XCTAssertThrowsError(try ReviewJourney.edit(twin, store: store, make: make)) {
            XCTAssertEqual($0 as? ReviewStore.EditError, .duplicate)
        }
        try settle()
        let id = try XCTUnwrap(card.id)
        try refuse("DELETE", on: "card")
        XCTAssertThrowsError(try ReviewJourney.delete(id, store: store, make: make))
        XCTAssertNotNil(try store.card(id: id))
        try settle()
        try execute("DROP TRIGGER refus")
        try ReviewJourney.delete(id, store: store, make: make)
        XCTAssertNil(try store.card(id: id))
        try assertJournal(roots: 4, ["[info] [cartes] op=#0 étape=carte_modification issue=debut",
                                     "[info] [cartes] op=#0 étape=carte_modification issue=succes t=0ms",
                                     "[info] [cartes] op=#1 étape=carte_modification issue=debut",
                                     "[info] [cartes] op=#1 étape=carte_modification_doublon issue=refus t=0ms",
                                     "[info] [cartes] op=#2 étape=carte_suppression issue=debut",
                                     "[erreur] [cartes] op=#2 étape=carte_suppression issue=erreur cause=GRDB.DatabaseError#1811 t=0ms",
                                     "[info] [cartes] op=#3 étape=carte_suppression issue=debut",
                                     "[info] [cartes] op=#3 étape=carte_suppression issue=succes t=0ms"])
    }

    /// Réponse refusée à l'insertion de l'historique, puis retour refusé à la suppression d'un historique réel : carte et
    /// historique inchangés, même erreur que l'appel direct.
    func testRefusedAnswerAndUndoAreErrorsAndChangeNothing() throws {
        let card = try store.add(try studyCard()), fresh = try rows(store)
        let (updated, log) = try ReviewScheduler(settings: settings).review(card, grade: .again, now: now, duration: 1)
        try refuse("INSERT", on: "reviewLog")
        let directAnswer = try caught { try self.store.record(updated, log: log) }
        let answer = try caught {
            _ = try ReviewJourney.answer(card, grade: .again, settings: self.settings, store: self.store, now: self.now, duration: 1, make: self.make)
        }
        assertSame(answer, directAnswer)
        XCTAssertEqual(try rows(store), fresh, "carte et historique inchangés")
        try settle()

        try execute("DROP TRIGGER refus")
        let logId = try XCTUnwrap(try store.record(updated, log: log).id), answered = try rows(store)
        try refuse("DELETE", on: "reviewLog")
        let directUndo = try caught { try self.store.undo(restoring: card, logId: logId) }
        assertSame(try caught { try ReviewJourney.undo(restoring: card, logId: logId, store: self.store, make: self.make) }, directUndo)
        XCTAssertEqual(try rows(store), answered, "carte et historique inchangés")
        try assertJournal(roots: 2, ["[info] [revision] op=#0 étape=revision_reponse issue=debut",
                                     "[erreur] [revision] op=#0 étape=revision_reponse issue=erreur cause=GRDB.DatabaseError#1811 t=0ms",
                                     "[info] [revision] op=#1 étape=revision_retour issue=debut",
                                     "[erreur] [revision] op=#1 étape=revision_retour issue=erreur cause=GRDB.DatabaseError#1811 t=0ms"])
    }

    // MARK: - Mode normal et fabrique de production

    func testNormalModeWritesOnlyErrors() throws {
        center.setDetailed(false)
        guard case .added(let card) = try write(deck: deckId) else { return XCTFail("ajout attendu") }
        try refuse("INSERT", on: "reviewLog")
        _ = try caught { _ = try ReviewJourney.answer(card, grade: .good, settings: self.settings, store: self.store, now: self.now,
                                                      duration: 1, make: self.make) }
        try assertJournal(roots: 2, ["[erreur] [revision] op=#1 étape=revision_reponse issue=erreur cause=GRDB.DatabaseError#1811 t=0ms"])
    }

    /// Zone et absence de parent seulement : la référence et le centre partagé du défaut sont prouvés par le diff.
    func testProductionFactoryOpensARootInTheGivenZone() {
        let j = ReviewJourney.app(.revision, "revision_reponse", docId)
        XCTAssertEqual(j.zone, .revision)
        XCTAssertNil(j.parent)
        j.cancel("revision_reponse")
    }
}

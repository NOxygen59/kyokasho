// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@_spi(Testing) import DiagnosticKit
import GRDB
@testable import ReviewKit
import XCTest

/// PLAN-DIAG-001 E3 tranche 4 (inventaire `E3-T4-INVENTAIRE-CARTES-v2.md`, AV-DIAG-005) : opérations des cartes sur une
/// vraie base jetable — même repli, événement complet sur une vraie erreur, silence sinon (passage prouvé).
final class ReviewDiagnosedOperationsTests: XCTestCase {
    var root: URL!
    var store: ReviewStore!
    var events: [DiagnosticEvent] = []
    var fieldsBuilt = 0
    var inserts = 0
    var report: ReviewStoreReads.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-cartes-diag-" + UUID().uuidString)
        store = try ReviewStore.open(directory: root)
        events = []
    }

    override func tearDown() {
        chmod(store.mediaRoot.path, 0o755)
        try? FileManager.default.removeItem(at: root)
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

    func assertFallback(_ event: DiagnosticEvent?, _ step: String, cause: DiagnosticCause,
                        file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, .cartes, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertNil(event.ref, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
    }

    func execute(_ sql: String) throws { try store.writer.write { try $0.execute(sql: sql) } }
    var deckId: Int64 { get throws { try XCTUnwrap(try store.decks().first?.id) } }
    var templateId: Int64 { get throws { try XCTUnwrap(try store.templates().first?.id) } }

    // MARK: - Sites 3 à 6 (plafonnés)

    func testSites3To6NominalReadsReturnData() throws {
        let filter = DiagnosticOnceFilter()
        XCTAssertFalse(ReviewStoreReads.decks(store, filter: filter, report: report).isEmpty)
        XCTAssertFalse(ReviewStoreReads.templates(store, filter: filter, report: report).isEmpty)
        try store.add(StudyCard(deckId: try deckId, templateId: try templateId, key: "図|ず", fields: ["Mot": "図"]))
        XCTAssertEqual(ReviewStoreReads.counts(store, settings: ReviewSettings(), filter: filter, report: report).new, 1, "compteur non nul")
        XCTAssertEqual(ReviewStoreReads.existingKeys(store, ["図|ず", "絵|え"], filter: filter, report: report), ["図|ず"])
        XCTAssertTrue(events.isEmpty)
    }

    func testSite3DecksFailureIsCapped() throws {
        let filter = DiagnosticOnceFilter()
        try execute("ALTER TABLE deck RENAME TO deck_cache")
        let expected = try measured { try self.store.decks() }
        var reads = 0
        let counting: (ReviewStore) throws -> [Deck] = { reads += 1; return try $0.decks() }
        XCTAssertEqual(ReviewStoreReads.decks(store, filter: filter, report: report, read: counting), [])
        XCTAssertEqual(ReviewStoreReads.decks(store, filter: filter, report: report, read: counting), [], "seconde lecture : même repli")
        XCTAssertEqual(reads, 2, "chaque appel relit réellement")
        XCTAssertEqual(events.count, 1, "deux appels, même cause : une émission")
        assertFallback(events.first, "cartes_paquets_lecture", cause: expected)
        filter.reset()
        _ = ReviewStoreReads.decks(store, filter: filter, report: report)
        XCTAssertEqual(events.count, 2, "lancement neuf : réémission")
    }

    func testSite4TemplatesFailureIsCapped() throws {
        let filter = DiagnosticOnceFilter()
        try execute("ALTER TABLE noteTemplate RENAME TO noteTemplate_cache")
        let expected = try measured { try self.store.templates() }
        var reads = 0
        let counting: (ReviewStore) throws -> [NoteTemplate] = { reads += 1; return try $0.templates() }
        XCTAssertEqual(ReviewStoreReads.templates(store, filter: filter, report: report, read: counting), [])
        XCTAssertEqual(ReviewStoreReads.templates(store, filter: filter, report: report, read: counting), [])
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_modeles_lecture", cause: expected)
    }

    func testSite5CountsFailureIsCapped() throws {
        let filter = DiagnosticOnceFilter()
        try execute("ALTER TABLE reviewLog RENAME TO reviewLog_cache")
        let expected = try measured { try self.store.counts(settings: ReviewSettings()) }
        var reads = 0
        let counting: (ReviewStore, ReviewSettings) throws -> ReviewStore.Counts = { reads += 1; return try $0.counts(settings: $1) }
        XCTAssertEqual(ReviewStoreReads.counts(store, settings: ReviewSettings(), filter: filter, report: report, read: counting), ReviewStore.Counts())
        XCTAssertEqual(ReviewStoreReads.counts(store, settings: ReviewSettings(), filter: filter, report: report, read: counting), ReviewStore.Counts())
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_compteurs_lecture", cause: expected)
    }

    func testSite6KeysFailureIsCappedAndAddsNothing() throws {
        let filter = DiagnosticOnceFilter()
        try execute("ALTER TABLE card RENAME TO card_cache")
        let expected = try measured { try self.store.existingKeys(["図|ず"]) }
        var reads = 0
        let counting: (ReviewStore, [String]) throws -> Set<String> = { reads += 1; return try $0.existingKeys($1) }
        XCTAssertEqual(ReviewStoreReads.existingKeys(store, ["図|ず"], filter: filter, report: report, read: counting), [], "aucune coche ajoutée")
        XCTAssertEqual(ReviewStoreReads.existingKeys(store, ["絵|え"], filter: filter, report: report, read: counting), [])
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_cles_lecture", cause: expected)
    }

    func testCappedStepsDoNotSuppressEachOther() throws {
        let filter = DiagnosticOnceFilter()
        try execute("ALTER TABLE deck RENAME TO deck_cache")
        try execute("ALTER TABLE noteTemplate RENAME TO noteTemplate_cache")
        _ = ReviewStoreReads.decks(store, filter: filter, report: report)
        _ = ReviewStoreReads.templates(store, filter: filter, report: report)
        XCTAssertEqual(events.map { $0.step.description }, ["cartes_paquets_lecture", "cartes_modeles_lecture"])
    }

    // MARK: - Sites 7 et 8 : recherche de doublon

    func testCardExistsPaths() throws {
        try store.add(StudyCard(deckId: try deckId, templateId: try templateId, key: "図|ず", fields: [:]))
        XCTAssertTrue(ReviewStoreReads.cardExists(store, key: "図|ず", step: "cartes_doublon_lecture", report: report))
        XCTAssertFalse(ReviewStoreReads.cardExists(store, key: "絵|え", step: "cartes_doublon_lecture", report: report))
        XCTAssertTrue(events.isEmpty, "trouvée ou absente : silence")
        try execute("ALTER TABLE card RENAME TO card_cache")
        let expected = try measured { try self.store.card(key: "図|ず") }
        XCTAssertFalse(ReviewStoreReads.cardExists(store, key: "図|ず", step: "cartes_doublon_lecture", report: report),
                       "lecture en erreur : `false`, l'ajout continue comme avant")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_doublon_lecture", cause: expected)
    }

    // MARK: - Décision d'écriture (sites 8 à 11)

    func write(key: String = "図|ず", deck: Int64?? = nil, template: Int64?? = nil, image: Data? = nil,
               audio: (Data, String)? = nil) throws -> ReviewCardWriter.Outcome {
        ReviewCardWriter.write(store: store, key: key, makeFields: { [unowned self] in self.fieldsBuilt += 1; return ["Mot": "図"] },
                               deckId: try deck ?? deckId, templateId: try template ?? templateId,
                               image: image, audio: audio, tags: ["kyokasho"], documentId: "doc", page: 2, report: report,
                               insert: { [unowned self] card in self.inserts += 1; return try self.store.add(card) })
    }

    func mediaFiles() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: store.mediaRoot.path).sorted() }

    func testDuplicateComesBeforeAnyWriteAndBeforeTheDeckGuard() throws {
        try store.add(StudyCard(deckId: try deckId, templateId: try templateId, key: "図|ず", fields: [:]))
        let before = try store.cards().count
        XCTAssertEqual(try write(deck: .some(nil), image: Data("img neuve".utf8), audio: (Data("son neuf".utf8), "mp3")), .duplicate,
                       "doublon trouvé en base, même sans paquet")
        XCTAssertEqual(try store.cards().count, before, "aucune écriture de carte")
        XCTAssertEqual(try mediaFiles(), [], "aucun média écrit")
        XCTAssertEqual(fieldsBuilt, 0, "aucun champ calculé pour un doublon")
        XCTAssertEqual(inserts, 0, "aucune tentative d'écriture de carte")
        XCTAssertTrue(events.isEmpty)
    }

    func testNoDeckOrTemplateWritesNothing() throws {
        XCTAssertEqual(try write(deck: .some(nil), image: Data("img".utf8)), .noDeckOrTemplate)
        XCTAssertEqual(try write(template: .some(nil), image: Data("img".utf8)), .noDeckOrTemplate)
        XCTAssertEqual(try mediaFiles(), [])
        XCTAssertEqual(try store.cards().count, 0)
        XCTAssertEqual(fieldsBuilt, 0, "aucun champ calculé sans paquet ni modèle")
        XCTAssertEqual(inserts, 0, "aucune tentative d'écriture de carte")
        XCTAssertTrue(events.isEmpty)
    }

    func testNominalWriteStoresMediaAndCard() throws {
        guard case .added(let card) = try write(image: Data("img".utf8), audio: (Data("son".utf8), "mp3")) else { return XCTFail() }
        let stored = try XCTUnwrap(try store.card(key: "図|ず"))
        XCTAssertEqual(stored.id, card.id)
        XCTAssertNotNil(stored.fields["Image"])
        XCTAssertNotNil(stored.fields["Audio"])
        XCTAssertEqual(stored.sourceDocumentId, "doc")
        XCTAssertEqual(stored.sourcePage, 2)
        XCTAssertEqual(try mediaFiles().count, 2)
        XCTAssertEqual(inserts, 1, "ajout réussi en une seule tentative")
        XCTAssertTrue(events.isEmpty)
    }

    func testMediaWriteFailureOmitsOnlyThatFieldAndTheCardIsStillAdded() throws {
        XCTAssertEqual(chmod(store.mediaRoot.path, 0o500), 0)
        addTeardownBlock { [store] in XCTAssertEqual(chmod(store!.mediaRoot.path, 0o755), 0) }
        let probe = store.mediaRoot.appendingPathComponent("sonde")
        let expected = try measured { try Data("x".utf8).write(to: probe, options: .atomic) }
        guard case .added = try write(image: Data("img inédite".utf8)) else { return XCTFail() }
        var stored = try XCTUnwrap(try store.card(key: "図|ず"))
        XCTAssertNil(stored.fields["Image"], "champ image omis")
        XCTAssertEqual(stored.fields["Mot"], "図", "ajout poursuivi")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_media_image_non_enregistre", cause: expected)
        events = []
        guard case .added = try write(key: "絵|え", audio: (Data("son inédit".utf8), "mp3")) else { return XCTFail() }
        stored = try XCTUnwrap(try store.card(key: "絵|え"))
        XCTAssertNil(stored.fields["Audio"])
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_media_audio_non_enregistre", cause: expected)
    }

    func testCardWriteRefusalIsWriteFailedAndEmits() throws {
        _ = try deckId
        _ = try templateId
        try execute("CREATE TRIGGER refus BEFORE INSERT ON card BEGIN SELECT RAISE(ABORT, 'refus'); END")
        let expected = try measured {
            try self.store.add(StudyCard(deckId: try self.deckId, templateId: try self.templateId, key: "témoin", fields: [:]))
        }
        XCTAssertEqual(try write(image: Data("img".utf8)), .writeFailed)
        XCTAssertNil(try store.card(key: "図|ず"), "aucune carte")
        XCTAssertFalse(try store.decks().isEmpty, "les lectures restent possibles")
        XCTAssertEqual(try mediaFiles().count, 1, "média déjà écrit, non nettoyé (comme avant)")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_ajout_echec", cause: expected)
    }

    /// Lecture de doublon en erreur : l'écriture est tentée comme avant (ici elle échoue aussi, la table manquant), ce qui
    /// prouve que la recherche ne bloque pas.
    func testDuplicateLookupFailureContinuesToTheWrite() throws {
        let deck = try deckId, template = try templateId
        try execute("ALTER TABLE card RENAME TO card_cache")
        let lookup = try measured { try self.store.card(key: "図|ず") }
        let insert = try measured { try self.store.add(StudyCard(deckId: deck, templateId: template, key: "témoin", fields: [:])) }
        XCTAssertEqual(try write(deck: .some(deck), template: .some(template)), .writeFailed)
        XCTAssertEqual(events.count, 2)
        assertFallback(events.first, "cartes_doublon_lecture_ajout", cause: lookup)
        assertFallback(events.last, "cartes_ajout_echec", cause: insert)
        XCTAssertEqual(fieldsBuilt, 1)
        XCTAssertEqual(inserts, 1, "l'écriture a bien été tentée")
    }

    /// Lecture de doublon en erreur **et** configuration absente : garde atteinte, seul le site 8 émet, rien n'est écrit.
    func testDuplicateLookupFailureWithoutDeckStopsAtTheGuard() throws {
        try execute("ALTER TABLE card RENAME TO card_cache")
        let lookup = try measured { try self.store.card(key: "図|ず") }
        XCTAssertEqual(try write(deck: .some(nil), image: Data("img inédite".utf8)), .noDeckOrTemplate)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_doublon_lecture_ajout", cause: lookup)
        XCTAssertEqual(try mediaFiles(), [], "aucun média")
        XCTAssertEqual(fieldsBuilt, 0, "aucun champ calculé")
        XCTAssertEqual(inserts, 0, "aucune tentative d'écriture de carte")
    }

    // MARK: - Confidentialité

    func testRenderedLineCarriesNoCardData() throws {
        XCTAssertEqual(chmod(store.mediaRoot.path, 0o500), 0)
        addTeardownBlock { [store] in XCTAssertEqual(chmod(store!.mediaRoot.path, 0o755), 0) }
        _ = try write(key: "秘密|ひみつ", image: Data("img".utf8))
        XCTAssertEqual(events.count, 1)
        let line = DiagnosticLine.event(try XCTUnwrap(events.first), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("[erreur] [cartes] étape=cartes_media_image_non_enregistre issue=repli"), line)
        for leak in ["秘密", "ひみつ", "kyokasho-", ".jpg", "doc=", "/"] { XCTAssertFalse(line.contains(leak), line) }
    }
}

/// PLAN-DIAG-001 E3 tranche 6 (AV-DIAG-007 site 12, classe c) : cartes à exporter, lecture qui échoue → `nil` (l'app
/// affiche son message) au lieu d'une liste vide présentée comme « aucune carte ».
final class ExportCardsDiagnosticsTests: XCTestCase {
    var root: URL!
    var store: ReviewStore!
    var events: [DiagnosticEvent] = []
    var report: ReviewStoreReads.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-export-cartes-" + UUID().uuidString)
        store = try ReviewStore.open(directory: root)
        events = []
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func execute(_ sql: String) throws { try store.writer.write { try $0.execute(sql: sql) } }
    var deckId: Int64 { get throws { try XCTUnwrap(try store.decks().first?.id) } }
    var templateId: Int64 { get throws { try XCTUnwrap(try store.templates().first?.id) } }

    func measured(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch { let ns = error as NSError; return .systeme(domain: .test(ns.domain), code: ns.code) }
        XCTFail("l'appel direct devait échouer")
        return .aucune
    }

    func testSelectionKeepsOnlyThisDocumentAndTemplate() throws {
        let model = try templateId
        let other = try XCTUnwrap(try store.save(NoteTemplate(name: "Autre modèle", fieldNames: ["Mot"], front: "{{Mot}}", back: "{{Mot}}",
                                                              css: "")).id)
        XCTAssertNotEqual(model, other)
        func export() throws -> [StudyCard]? {
            try ReviewStoreReads.exportCards(store, documentId: "doc-secret", templateId: model, report: report)
        }
        XCTAssertEqual(try export(), [], "magasin vide : liste vide, pas nil")
        try store.add(StudyCard(deckId: try deckId, templateId: model, key: "絵|え", fields: ["Mot": "絵"], sourceDocumentId: "autre",
                                now: Date(timeIntervalSince1970: 100)))
        try store.add(StudyCard(deckId: try deckId, templateId: other, key: "森|もり", fields: ["Mot": "森"], sourceDocumentId: "doc-secret",
                                now: Date(timeIntervalSince1970: 150)))
        XCTAssertEqual(try export(), [], "magasin non vide, aucune carte éligible : liste vide (« Aucune carte créée »), pas nil")
        try store.add(StudyCard(deckId: try deckId, templateId: model, key: "図|ず", fields: ["Mot": "図"], sourceDocumentId: "doc-secret",
                                now: Date(timeIntervalSince1970: 200)))
        try store.add(StudyCard(deckId: try deckId, templateId: model, key: "川|かわ", fields: ["Mot": "川"], sourceDocumentId: "doc-secret",
                                now: Date(timeIntervalSince1970: 300)))
        XCTAssertEqual(try export()?.map(\.key), ["川|かわ", "図|ず"], "bon document et bon modèle seulement, plus récente d'abord")
        XCTAssertTrue(events.isEmpty)
    }

    func testFailureReturnsNilAndEmitsEachTime() throws {
        try execute("ALTER TABLE card RENAME TO card_cache")
        let expected = try measured { try self.store.cards(limit: 1_000_000) }
        var reads = 0
        let counting: (ReviewStore) throws -> [StudyCard] = { reads += 1; return try $0.cards(limit: 1_000_000) }
        for _ in 0..<2 { XCTAssertNil(try ReviewStoreReads.exportCards(store, documentId: "doc-secret", templateId: 1, report: report, read: counting)) }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(events.count, 2, "non plafonné : une émission par export demandé")
        for event in events {
            XCTAssertEqual(event.step.description, "export_cartes_lecture")
            XCTAssertEqual(event.level, .erreur)
            XCTAssertEqual(event.zone, .export)
            XCTAssertEqual(event.outcome, .repli)
            XCTAssertEqual(event.cause, expected)
            XCTAssertEqual(event.ref, DiagnosticCenter.shared.ref("doc-secret"))
            XCTAssertNil(event.op); XCTAssertNil(event.parent); XCTAssertNil(event.durationMs); XCTAssertNil(event.memoryMB)
            XCTAssertTrue(event.counts.isEmpty)
        }
        let line = DiagnosticLine.event(try XCTUnwrap(events.first), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("[erreur] [export] étape=export_cartes_lecture issue=repli"), line)
        XCTAssertFalse(line.contains("doc-secret"), line)
    }

    func testCancellationIsRethrownWithoutEvent() {
        XCTAssertThrowsError(try ReviewStoreReads.exportCards(store, documentId: "doc-secret", templateId: 1, report: report,
                                                           read: { _ in throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError, "ni nil ni message « cartes illisibles »")
        }
        XCTAssertTrue(events.isEmpty)
    }
}

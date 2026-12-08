// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
import OCRKit
import PDFKit
import ReaderCore
import ReviewKit
import XCTest

/// Enregistreur des racines E4 L10 (contrat r8 § 6 bis, P2.2) : remplace `PageShift.makeJourney` pendant une fixture
/// et donne à **chaque objet** réellement créé par `run` ou `reconcile` son propre récepteur. Les lignes sont rattachées
/// par identité d'objet, jamais regroupées par `op` (vérifié sur chaque ligne). Garde aussi la capture P2.1 de chaque
/// `finish` (`PageMutationJourney.testObserver`), rattachée à l'objet par son identité.
@MainActor final class JourneyRecorder {
    static let shared = JourneyRecorder()
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(DiagnosticEvent, DiagnosticLevel)] = []
        func add(_ e: DiagnosticEvent, _ l: DiagnosticLevel) { lock.withLock { stored.append((e, l)) } }
        var all: [(DiagnosticEvent, DiagnosticLevel)] { lock.withLock { stored } }
    }
    struct Root {
        let journey: DiagnosticJourney
        let sink: Sink
    }
    private(set) var made: [Root] = []
    private(set) var captures: [PageMutationCapture] = []
    /// Racines dont les lignes ont été lues (consommation exhaustive vérifiée par `assertAllConsumed`).
    private var consumed: Set<Int> = []
    /// r8.1 point 7 : nombre de racines déjà rendues par `single` (delta exact par action).
    private var cursor = 0

    func install() {
        made = []
        captures = []
        consumed = []
        cursor = 0
        PageShift.makeJourney = { [unowned self] zone, step in
            let sink = Sink()
            let j = DiagnosticJourney(zone, step, report: { e, l in sink.add(e, l) }, wants: { _ in true },
                                      now: { 0 }, memory: { nil })
            made.append(Root(journey: j, sink: sink))
            return j
        }
        PageMutationJourney.testObserver = { [unowned self] in captures.append($0) }
    }

    func uninstall() {
        PageShift.makeJourney = PageMutationJourney.center
        PageMutationJourney.testObserver = nil
        made = []
        captures = []
        consumed = []
        cursor = 0
    }

    /// r8.1 point 7 (P2.2) : **exactement une** racine créée depuis la lecture précédente (delta exact de l'action),
    /// lue en entier ; zéro ou deux nouvelles racines font échouer l'essai.
    func single(file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let fresh = made.count - cursor
        XCTAssertEqual(fresh, 1, "racines créées par l'action", file: file, line: line)
        guard fresh >= 1 else { return [] }
        return root(made.count - 1, file: file, line: line)
    }

    /// r8.1 point 7 : aucune racine nouvelle depuis la lecture précédente (action qui ne doit pas en ouvrir).
    func assertNoNewRoot(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(made.count, cursor, "aucune racine attendue", file: file, line: line)
        cursor = made.count
    }

    /// Silence de la préparation (r8.1 point 7) : rien créé ni capturé avant le bloc d'essai.
    func assertSilent(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(made.isEmpty && captures.isEmpty, "racine ou capture pendant \(what)", file: file, line: line)
    }

    /// Lignes de chaque racine créée, dans l'ordre de création : `étape issue [compteurs] [cause]`.
    func roots(file: StaticString = #filePath, line: UInt = #line) -> [[String]] {
        made.indices.map { root($0, file: file, line: line) } // lit tout : delta remis à zéro (action préparatoire)
    }

    /// Lignes de la racine d'indice `i` seulement (les autres peuvent être encore ouvertes) : flux complet non filtré
    /// de **son** récepteur ; `op` de chaque ligne = `op` de l'objet (assertion, jamais clé de tri).
    func root(_ i: Int, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        guard made.indices.contains(i) else { // racine attendue jamais créée par la fabrique : échec, pas un plantage
            XCTFail("racine \(i) absente (\(made.count) créées)", file: file, line: line)
            return []
        }
        let r = made[i]
        XCTAssertFalse(consumed.contains(i), "racine \(i) relue : chaque racine est consommée une seule fois",
                       file: file, line: line)
        consumed.insert(i)
        cursor = max(cursor, i + 1) // r8.1 point 7 : delta compté depuis la dernière racine lue
        XCTAssertTrue(r.journey.flush(), file: file, line: line)
        XCTAssertTrue(r.journey.isClosed, "racine close", file: file, line: line)
        XCTAssertEqual(r.journey.extraFinishes, 0, "aucune fin en trop", file: file, line: line)
        // r8.1 point 7 : une capture P2.1 par racine close (`finish`, seule entrée terminale), consommée ici.
        XCTAssertEqual(captures.filter { $0.journey == ObjectIdentifier(r.journey) }.count, 1,
                       "une capture par racine", file: file, line: line)
        return r.sink.all.map { e, level in
            // Zone attendue de la **famille**, déduite de l'étape (Drive : `drive_import*`, sinon `pages_*`), jamais
            // celle de l'objet seul.
            let family: DiagnosticZone = "\(e.step)".hasPrefix("drive_import") ? .drive : .pages
            XCTAssertTrue("\(e.step)".hasPrefix("drive_import") || "\(e.step)".hasPrefix("pages_"),
                          "étape hors familles L10", file: file, line: line)
            XCTAssertEqual(e.op, r.journey.op, "ligne d'un autre objet", file: file, line: line)
            XCTAssertNil(e.ref, file: file, line: line)
            XCTAssertNil(e.parent, file: file, line: line)
            XCTAssertEqual(e.zone, family, "zone de la famille", file: file, line: line)
            XCTAssertEqual(r.journey.zone, family, "zone de l'objet", file: file, line: line)
            XCTAssertEqual(level, e.outcome == .erreur ? .erreur : .info, file: file, line: line)
            var parts = ["\(e.step)", e.outcome.rawValue]
            parts += e.counts.map { "\($0.name)=\($0.value)" }
            if e.cause != .aucune { parts.append("cause=\(e.cause.text)") }
            return parts.joined(separator: " ")
        }
    }

    /// Capture P2.1 de la racine `i` (une seule par objet : `finish` est l'unique entrée terminale).
    func capture(_ i: Int, file: StaticString = #filePath, line: UInt = #line) -> PageMutationCapture? {
        guard made.indices.contains(i) else { XCTFail("racine \(i) absente", file: file, line: line); return nil }
        let id = ObjectIdentifier(made[i].journey)
        let found = captures.filter { $0.journey == id }
        XCTAssertLessThanOrEqual(found.count, 1, "une capture par objet", file: file, line: line)
        return found.first
    }

    /// Toutes les racines créées ont été lues, et toute capture appartient à un objet de la fabrique.
    func assertAllConsumed(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(consumed, Set(made.indices), "racines non lues", file: file, line: line)
        let ids = Set(made.map { ObjectIdentifier($0.journey) })
        XCTAssertTrue(captures.allSatisfy { ids.contains($0.journey) }, "capture hors fabrique", file: file, line: line)
    }
}

/// r8.1 point 9 : objets `DiagnosticJourney` créés hors fabrique **par un mutant** (jamais en production : vide), retenus
/// pour que l'essai vide leur file avant de conclure à l'absence de ligne L10 sur le chemin par défaut.
@MainActor enum L10Retention {
    static var kept: [DiagnosticJourney] = []
    static func keep(_ j: DiagnosticJourney) -> DiagnosticJourney { kept.append(j); return j }
    static func flushAll() { for j in kept { XCTAssertTrue(j.flush()) }; kept = [] }
}

/// E4 lot L10 (`E4-L10-CONTRAT.md` r7 § 6, niveau 1 et 2) : le **vrai** `PageShift` (lien vers le fichier de l'app),
/// PDFKit, SQL et Review réels. Drive : le vrai `withDriveReplacement` avec contexte, conclu par la même frontière que
/// `importFromDrive` (`classify` + `finish`) ; `DriveViews` lui-même n'est pas exécuté ici (garde Python).
extension PageShiftRecoveryTests {
    func cause(_ error: Error) -> String { "cause=\(DiagnosticCause.from(error).text)" }
    var legacyLines: [String] { DiagnosticRecorder.shared.errors }
    /// r8.1 point 7 : la racine **unique** créée par l'action depuis la lecture précédente (delta exact).
    var lastRoot: [String] { JourneyRecorder.shared.single() }

    func assertNoLegacyDuplicate(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(legacyLines.contains { $0.contains("modification des pages à reprendre") }, "ligne `block` doublée",
                       file: file, line: line)
        XCTAssertFalse(legacyLines.contains { $0.contains("Remplacement suspendu") }, "ligne héritée doublée",
                       file: file, line: line)
    }

    /// Même conclusion que `importFromDrive` pour un cours existant (plan éventuel) : classify + finish.
    @discardableResult
    func driveImport<T>(_ model: AppModel, documentId: String, replacement: PageShift.DriveReplacement?,
                        operation: () async throws -> T) async -> [String] {
        let index = JourneyRecorder.shared.made.count
        let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
        let context = PageMutationContext()
        do {
            _ = try await PageShift.withDriveReplacement(model, documentId: documentId, replacement: replacement,
                                                         context: context, operation: operation)
            journey.finish(.returnedDrive(.classify(hadExisting: true, isNew: false, planned: replacement != nil,
                                                    completeReturned: context.completeReturned)), context: context)
        } catch {
            journey.finish(.thrown(error), context: context)
        }
        return JourneyRecorder.shared.root(index)
    }

    func assertRoot(_ got: [String], _ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(got, expected, file: file, line: line)
    }

    // MARK: Pages : succès

    func testL10NominalMutationsSucceedWithValidatedCount() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 4)
            let added = try await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4)
            XCTAssertEqual(added, [])
            XCTAssertEqual(lastRoot, ["pages_ajout debut", "pages_ajout succes pages=4"])
            let four = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.removePages(model, document: four, pages: [0])
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=3"])
            let three = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.restorePages(model, document: three, archiveId: try archiveId(model, doc))
            XCTAssertEqual(lastRoot, ["pages_restauration debut", "pages_restauration succes pages=4"])
            XCTAssertEqual(JourneyRecorder.shared.made.count, 3)
            XCTAssertTrue(steps.isEmpty)
            XCTAssertTrue(legacyLines.isEmpty)
        }
    }

    // MARK: Pages : gardes opérationnelles

    func testL10OperationalGuardsRefuse() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            model.openDocumentId = doc.id
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            model.openDocumentId = nil
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_document_ouvert refus"])

            LibraryBackupService.inProgress = true
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            LibraryBackupService.inProgress = false
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_sauvegarde_en_cours refus"])

            // Seconde opération sur le même document pendant l'attente de la première.
            let before = JourneyRecorder.shared.made.count
            model.onDrain = {
                model.onDrain = nil
                await self.assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [1]) })
            }
            try await PageShift.removePages(model, document: doc, pages: [0])
            // Racines lues une fois toutes closes, dans l'ordre de création : l'externe, puis l'interne.
            let made = newRoots(since: before, 2)
            XCTAssertEqual(made, [["pages_retrait debut", "pages_retrait succes pages=1"],
                                  ["pages_retrait debut", "pages_retrait_operation_en_cours refus"]])
        }
    }

    func testL10GuardsAfterWaitRefuse() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            model.onDrain = { AITaskCenter.shared.jobs = [.init(key: "scan|\(doc.id)")] }
            defer { AITaskCenter.shared.jobs = []; model.onDrain = nil }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_lecture_ia refus"])
            model.onDrain = nil
            AITaskCenter.shared.jobs = []

            try Data("étranger".utf8).write(to: markerURL)
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_reprise_en_attente refus"])
            try FileManager.default.removeItem(at: markerURL)

            PageShift.checkpoint = { name in if name == "build.after" { model.openDocumentId = doc.id } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            PageShift.checkpoint = nil
            model.openDocumentId = nil
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_occupe_apres_preparation refus"])
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2, "rien modifié")
        }
    }

    // MARK: Pages : annulation et gardes de données

    func testL10CancellationBeforeEffectsAndNotAfterwards() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let task = Task { @MainActor in try await PageShift.removePages(model, document: doc, pages: [0]) }
            task.cancel()
            await assertThrowsAsync({ try await task.value })
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_preparation annule"])

            // `CancellationError` à un point non admissible : erreur `.inconnue`, jamais `annule`.
            PageShift.checkpoint = { name in if name == "build.after" { throw CancellationError() } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            PageShift.checkpoint = nil
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_preparation erreur cause=inconnue"])
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2)
        }
    }

    func testL10DataGuardsFalseAndReadThatThrows() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            model.persistentStorageAvailable = false
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            model.persistentStorageAvailable = true
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_bases_indisponibles erreur cause=donnees-invalides"])

            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 2)
            await assertThrowsAsync({ try await PageShift.apply(model, document: doc, merged: merged, offset: 0, newCount: 2) })
            XCTAssertEqual(lastRoot, ["pages_ajout debut", "pages_ajout_document_change erreur cause=donnees-invalides"])

            // Restauration : copie absente (condition fausse) contre copie altérée (validation qui lève).
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            let original = root.appendingPathComponent("PageShift/\(archive)/original.pdf")
            let bytes = try Data(contentsOf: original)
            try bytes.appendingGarbage().write(to: original)
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) })
            XCTAssertEqual(lastRoot, ["pages_restauration debut", "pages_restauration_copie_invalide erreur cause=autre#1"])
            try FileManager.default.removeItem(at: original)
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) })
            XCTAssertEqual(lastRoot, ["pages_restauration debut",
                                      "pages_restauration_copie_absente erreur cause=donnees-invalides"])
            XCTAssertTrue(legacyLines.isEmpty)
            XCTAssertFalse(journalExists(root))
        }
    }

    /// Constat R2 passage 2 n° 4 : aux deux sites obligatoires, une lecture qui **aboutit** à une valeur fausse donne
    /// `donnees-invalides` à l'étape du site, sans compteur et sans effet (contre la lecture qui lève, plus bas).
    func testL10DataGuardsFalseByAReadThatSucceedsAtMandatorySites() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            // Garde finale (retrait) : la relecture du document aboutit, mais le compte a changé pendant la préparation.
            PageShift.checkpoint = { name in
                if name == "build.after" {
                    try self.setPageCount(model, doc.id, 7)
                }
            }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            PageShift.checkpoint = nil
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_document_change erreur cause=donnees-invalides"])
            XCTAssertFalse(journalExists(root))
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 7, "seule la modification du test")
            XCTAssertEqual(PDFDocument(url: model.storage.url(for: doc.id))?.pageCount, 2, "PDF intact")
            try setPageCount(model, doc.id, 2)

            // Plan de restauration relu : la lecture aboutit à un plan valide mais différent (une carte de plus).
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            let before = try model.database.restorationPlan(documentId: doc.id, archiveId: archive)
            PageShift.checkpoint = { name in
                if name == "build.after" {
                    try model.database.writer.write { db in
                        let pageId = try XCTUnwrap(String.fetchOne(db, sql: "SELECT pageId FROM pageEditRow WHERE editId = ? LIMIT 1",
                                                                   arguments: [archive]))
                        try db.execute(sql: "INSERT INTO pageEditRow (editId, tableName, pageId, rowJSON) VALUES (?, 'card', ?, ?)",
                                       arguments: [archive, pageId, Data(#"{"id":{"integer":{"_0":999}}}"#.utf8)])
                    }
                }
            }
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) })
            PageShift.checkpoint = nil
            let after = try model.database.restorationPlan(documentId: doc.id, archiveId: archive)
            XCTAssertNotEqual(after, before, "plan valide mais différent")
            XCTAssertNotNil(after.cards[999], "la lecture aboutit et voit la carte ajoutée")
            XCTAssertEqual(lastRoot, ["pages_restauration debut",
                                      "pages_restauration_document_change erreur cause=donnees-invalides"])
            XCTAssertFalse(journalExists(root))
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 1, "rien restauré")
            XCTAssertTrue(legacyLines.isEmpty)
        }
    }

    /// Écriture SQL synchrone du harnais (hors du `write` asynchrone choisi dans un contexte `async`).
    func setPageCount(_ model: AppModel, _ documentId: String, _ count: Int) throws {
        try model.database.writer.write {
            try $0.execute(sql: "UPDATE document SET pageCount = ? WHERE id = ?", arguments: [count, documentId])
        }
    }

    /// Renomme une table pour qu'une lecture SQL lève vraiment (synchrone : appelable depuis un point de contrôle).
    func renameTable(_ model: AppModel, _ from: String, _ to: String) throws {
        try model.database.writer.write { try $0.execute(sql: "ALTER TABLE \(from) RENAME TO \(to)") }
    }

    /// Constat R2 n° 4 : aux sites obligatoires, la **lecture qui lève** garde l'étape du site et sa cause réelle (jamais
    /// `donnees-invalides`), contre la condition fausse déjà éprouvée.
    func testL10ReadsThatThrowAtMandatorySitesKeepTheirRealCause() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            // Garde finale de cohérence (retrait) : la relecture du document lève après la préparation.
            PageShift.checkpoint = { name in if name == "build.after" { try self.renameTable(model, "document", "documentCache") } }
            var thrown: Error?
            do { try await PageShift.removePages(model, document: doc, pages: [0]) } catch { thrown = error }
            PageShift.checkpoint = nil
            try renameTable(model, "documentCache", "document")
            let finalRead = try XCTUnwrap(thrown)
            XCTAssertNotEqual(cause(finalRead), "cause=donnees-invalides")
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_document_change erreur \(cause(finalRead))"])
            XCTAssertFalse(journalExists(root))
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2)

            // Plan de restauration relu : sa lecture lève après la préparation.
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            PageShift.checkpoint = { name in if name == "build.after" { try self.renameTable(model, "pageEdit", "pageEditCache") } }
            thrown = nil
            do { try await PageShift.restorePages(model, document: removed, archiveId: archive) } catch { thrown = error }
            PageShift.checkpoint = nil
            try renameTable(model, "pageEditCache", "pageEdit")
            let planRead = try XCTUnwrap(thrown)
            XCTAssertNotEqual(cause(planRead), "cause=donnees-invalides")
            XCTAssertEqual(lastRoot, ["pages_restauration debut", "pages_restauration_document_change erreur \(cause(planRead))"])
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 1, "rien restauré")

            // Ancien journal : la lecture SQL du compte lève → `pages_reprise_echec`, cause réduite, J vrai.
            let old = PageShift.Pending(documentId: doc.id, offset: 1, oldCount: 1, oldSize: removed.fileSize, newCount: 2,
                                        newSize: 1, stage: "db")
            try writePDF(model.storage.url(for: doc.id), pages: 1)
            let bytes = try JSONEncoder().encode(old)
            try bytes.write(to: markerURL)
            try renameTable(model, "document", "documentCache")
            PageShift.reconcile(model)
            let sqlRead: Error = { do { _ = try model.database.document(id: doc.id); return CancellationError() } catch { return error } }()
            try renameTable(model, "documentCache", "document")
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_echec erreur reprise_requise=1 \(cause(sqlRead))"])
            XCTAssertEqual(try Data(contentsOf: markerURL), bytes, "journal gardé, octets identiques")
            assertNoLegacyDuplicate()
        }
    }

    // MARK: Pages : journal (E, J)

    func testL10JournalBeforeVersusAfterAndPhaseAfterJournal() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let loss = cause(PowerLoss.simulated)
            PageShift.checkpoint = { name in if name == "journal.before" { throw PowerLoss.simulated } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_preparation erreur \(loss)"])
            XCTAssertFalse(journalExists(root))

            // `journal.after` : E faux, `W` déposé avant la panne, marqueur propre conservé → J vrai.
            PageShift.checkpoint = { name in if name == "journal.after" { throw PowerLoss.simulated } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            PageShift.checkpoint = nil
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_preparation erreur reprise_requise=1 \(loss)"])
            XCTAssertTrue(journalExists(root))
            XCTAssertNotNil(model.storageRecoveryError, "effet de `block` conservé")
            assertNoLegacyDuplicate()
            try assertUnshifted(model, doc, card)

            // Reprise de ce journal : une racine propre, puis plus aucune.
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes v3=1"])
            let count = JourneyRecorder.shared.made.count
            PageShift.reconcile(model)
            XCTAssertEqual(JourneyRecorder.shared.made.count, count, "sans journal : aucune racine")
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 1)
        }
    }

    /// P3 « Pannes aux bras atteints » : une coupure (`PowerLoss`) à chaque crochet **atteint** de l'annexe A
    /// (compte positif, phase 1 pour les trois mutations, phase 2 pour la reprise v3), une fixture neuve par ligne.
    /// Attendus littéraux fixés par la règle du § 3 a, jamais lus sur la sortie : avant le dépôt du journal, E et J faux
    /// (`F_preparation`) ; `journal.after` (dans `save`, avant son retour) : E faux, J vrai (`F_preparation`,
    /// `reprise_requise=1`) ; après le retour de `save` : E et J vrais (`F_apres_journal`) ; reprise : `pages_reprise_echec`,
    /// J vrai. Crochets non atteints de l'annexe (compte 0) : la mutation réussit, une racine `succes`.
    func testL10FaultsAtReachedArms() async throws {
        let before = ["build.after", "journal.before"]
        let afterSave = ["database.before", "database.after", "pdf.before", "pdf.after", "report.before", "report.after",
                         "drafts.before", "drafts.after", "cards.before", "cards.after", "complete.before",
                         "files.backup", "files.installed"]
        let unreached = ["corrections.decodage", "files.before", "modes.before", "modes.after", "purge.database"]
        let loss = cause(PowerLoss.simulated)
        var expected: [(String, String, [String])] = []
        for family in ["ajout", "retrait", "restauration"] {
            let f = "pages_\(family)"
            let pages = ["ajout": 4, "retrait": 1, "restauration": 2][family]!
            for site in before { expected.append((family, site, ["\(f) debut", "\(f)_preparation erreur \(loss)"])) }
            expected.append((family, "journal.after", ["\(f) debut", "\(f)_preparation erreur reprise_requise=1 \(loss)"]))
            for site in afterSave {
                expected.append((family, site, ["\(f) debut", "\(f)_apres_journal erreur reprise_requise=1 \(loss)"]))
            }
            for site in unreached { expected.append((family, site, ["\(f) debut", "\(f) succes pages=\(pages)"])) }
        }
        for site in afterSave {
            expected.append(("reprise", site, ["pages_reprise debut", "pages_reprise_echec erreur reprise_requise=1 \(loss)"]))
        }
        XCTAssertEqual(expected.count, 3 * 21 + 13)
        for (family, site, lines) in expected {
            try await withFixture { model, doc, root in
                _ = try seed(model, doc)
                let arm: (String) throws -> Void = { name in if name == site { throw PowerLoss.simulated } }
                var reached = false
                let count = { (name: String) in if name == site { reached = true } }
                switch family {
                case "ajout":
                    let merged = root.appendingPathComponent("input.pdf")
                    try writePDF(merged, pages: 4)
                    PageShift.checkpoint = { count($0); try arm($0) }
                    _ = try? await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4)
                case "retrait":
                    PageShift.checkpoint = { count($0); try arm($0) }
                    _ = try? await PageShift.removePages(model, document: doc, pages: [0])
                case "restauration":
                    try await PageShift.removePages(model, document: doc, pages: [0])
                    XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "préparation \(site)")
                    let two = try XCTUnwrap(model.database.document(id: doc.id))
                    let archive = try archiveId(model, doc)
                    PageShift.checkpoint = { count($0); try arm($0) }
                    _ = try? await PageShift.restorePages(model, document: two, archiveId: archive)
                default:
                    // Journal v3 posé par une coupure après `save`, puis reprise coupée au crochet visé.
                    PageShift.checkpoint = { name in if name == "complete.before" { throw PowerLoss.simulated } }
                    _ = try? await PageShift.removePages(model, document: doc, pages: [0])
                    XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_apres_journal erreur reprise_requise=1 \(loss)"],
                                   "préparation \(site)")
                    XCTAssertTrue(journalExists(root), "\(site) : journal à reprendre")
                    PageShift.checkpoint = { count($0); try arm($0) }
                    PageShift.reconcile(model)
                }
                PageShift.checkpoint = nil
                XCTAssertEqual(reached, !unreached.contains(site), "\(family) \(site) : atteinte")
                XCTAssertEqual(lastRoot, lines, "\(family) \(site)")
                if lines.last!.contains("reprise_requise=1") {
                    XCTAssertTrue(journalExists(root), "\(family) \(site) : J vrai, journal conservé")
                }
            }
        }
    }

    /// P3 « Pannes aux bras atteints », Drive avec contexte (`contexte-drive-coupure@*` et `reprise-drive-coupure@*` de
    /// l'annexe A) : vrai `withDriveReplacement` et vrai `replace`, coupure au crochet. Attendus fixés par la règle § 3 a :
    /// avant le retour de `save` (`journal.before`, `journal.after`, où la base retire notre propre marqueur) : E et J faux,
    /// `drive_import_preparation` ; après : E et J vrais, `drive_import_apres_journal reprise_requise=1` ; crochets non
    /// atteints (compte 0) : `succes remplace=1`. Reprise du journal laissé, coupée aux 11 crochets atteints en phase 2
    /// (dont `cards.after`, l'erreur générique de reprise d'un remplacement) : `pages_reprise_echec reprise_requise=1`.
    func testL10DriveFaultsAtReachedArms() async throws {
        let beforeSave = ["journal.before", "journal.after"]
        let afterSave = ["database.before", "database.after", "drafts.before", "drafts.after", "cards.before", "cards.after",
                         "complete.before", "files.before", "files.installed", "modes.before", "modes.after"]
        let unreached = ["build.after", "corrections.decodage", "files.backup", "pdf.before", "pdf.after", "report.before",
                         "report.after", "purge.database"]
        let loss = cause(PowerLoss.simulated)
        var rows: [(String, String, [String])] = beforeSave.map { ("action", $0, ["drive_import debut", "drive_import_preparation erreur \(loss)"]) }
        rows += afterSave.map { ("action", $0, ["drive_import debut", "drive_import_apres_journal erreur reprise_requise=1 \(loss)"]) }
        rows += unreached.map { ("action", $0, ["drive_import debut", "drive_import succes remplace=1"]) }
        rows += afterSave.map { ("reprise", $0, ["pages_reprise debut", "pages_reprise_echec erreur reprise_requise=1 \(loss)"]) }
        XCTAssertEqual(rows.count, 21 + 11)
        for (phase, site, lines) in rows {
            try await withFixture { model, doc, root in
                _ = try seed(model, doc)
                let (plan, newPDF) = try replacementPlan(root, pages: 3)
                let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
                defer { modesDone() }
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                var reached = false
                let arm = phase == "action" ? site : "complete.before"
                PageShift.checkpoint = { name in if name == arm { reached = true; throw PowerLoss.simulated } }
                let first = await driveImport(model, documentId: doc.id, replacement: plan) {
                    try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                         replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
                }
                PageShift.checkpoint = nil
                XCTAssertEqual(reached, !unreached.contains(arm), "\(phase) \(site) : atteinte")
                if phase == "action" {
                    XCTAssertEqual(first, lines, "\(site)")
                    XCTAssertEqual(journalExists(root), afterSave.contains(site), "\(site) : journal laissé selon J")
                    return
                }
                XCTAssertTrue(journalExists(root), "\(site) : journal à reprendre")
                var again = false
                PageShift.checkpoint = { name in if name == site { again = true; throw PowerLoss.simulated } }
                PageShift.reconcile(model)
                PageShift.checkpoint = nil
                XCTAssertTrue(again, "reprise \(site) : atteinte")
                XCTAssertEqual(lastRoot, lines, "reprise \(site)")
                XCTAssertTrue(journalExists(root), "reprise \(site) : J vrai, journal conservé")
            }
        }
    }

    /// P2.2, chemin hors fabrique : le vrai chemin par défaut (`DiagnosticCenter.shared`, récepteur du harnais
    /// branché par `connectCenter`, détail actif) reçoit bien une ligne `info` d'un objet de l'essai (contrôle positif,
    /// remise attestée par son `flush`) ; puis les trois mutations, une reprise et un import Drive passent par la
    /// fabrique et **aucune** ligne L10 (`pages_*`, `drive_import*`) n'arrive sur ce chemin. Une racine créée hors
    /// fabrique (mutant « émission qui contourne la fabrique ») y apparaîtrait. Les racines non maîtrisables restent
    /// couvertes par la garde Python, pas par ce relevé.
    func testL10NoL10LineOutsideTheFactoryWithPositiveControl() async throws {
        XCTAssertTrue(DiagnosticRecorder.connectCenter(), "récepteur du centre partagé tenu par le harnais")
        DiagnosticCenter.shared.setDetailed(true)
        defer { DiagnosticCenter.shared.setDetailed(false) }
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let witness = DiagnosticJourney(.pages, "l10_temoin_hors_fabrique")
            XCTAssertTrue(witness.flush())
            XCTAssertEqual(DiagnosticRecorder.shared.events.filter { $0.op == witness.op }.map { "\($0.step)" },
                           ["l10_temoin_hors_fabrique"], "contrôle positif : le chemin par défaut est écouté")
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 4)
            _ = try await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4)
            let four = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.removePages(model, document: four, pages: [0])
            let three = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.restorePages(model, document: three, archiveId: try archiveId(model, doc))
            PageShift.checkpoint = { name in if name == "complete.before" { throw PowerLoss.simulated } }
            _ = try? await PageShift.removePages(model, document: try XCTUnwrap(model.database.document(id: doc.id)), pages: [0])
            PageShift.checkpoint = nil
            PageShift.reconcile(model)
            let pages = newRoots(since: 0, 5) // cinq racines Pages, lues avant l'import (qui lit la sienne)
            let drive = await driveImport(model, documentId: doc.id, replacement: nil) { 1 }
            // r8.1 point 9 : un objet injecté hors fabrique (mutant) est retenu par `L10Retention` ; sa file est vidée
            // ici, avant le relevé, pour que l'absence soit prouvée par cette assertion et non par un retard de remise.
            L10Retention.flushAll()
            let outside = DiagnosticRecorder.shared.events.map { "\($0.step)" }
                .filter { $0.hasPrefix("pages_") || $0.hasPrefix("drive_import") }
            XCTAssertEqual(outside, [], "aucune ligne L10 hors fabrique")
            XCTAssertEqual(pages.count, 5, "cinq racines Pages, toutes par la fabrique")
            XCTAssertEqual(drive, ["drive_import debut", "drive_import succes identique=1"], "une racine Drive par la fabrique")
            XCTAssertEqual(JourneyRecorder.shared.made.count, 6)
        }
    }

    func testL10CancellationAfterJournalIsUnknownErrorWithResume() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            PageShift.checkpoint = { name in if name == "database.after" { throw CancellationError() } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_apres_journal erreur reprise_requise=1 cause=inconnue"])
            assertNoLegacyDuplicate()
            // Même panne pendant la reprise : erreur, jamais `annule` ; puis reprise réussie.
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_echec erreur reprise_requise=1 cause=inconnue"])
            PageShift.checkpoint = nil
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes v3=1"])
            assertNoLegacyDuplicate()
        }
    }

    // MARK: Reprise

    func testL10ResumeFailuresCarryTheirSiteAndJournalProof() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try Data("{pas un journal".utf8).write(to: markerURL)
            PageShift.reconcile(model)
            let decode: Error = { do { _ = try JSONDecoder().decode(PageShift.Pending.self, from: Data("{pas un journal".utf8)); return CancellationError() } catch { return error } }()
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_journal_illisible erreur reprise_requise=1 \(cause(decode))"])

            let old = PageShift.Pending(documentId: doc.id, offset: 1, oldCount: 2, oldSize: doc.fileSize, newCount: 3,
                                        newSize: 1, stage: "inconnu")
            try JSONEncoder().encode(old).write(to: markerURL)
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_journal_ambigu erreur reprise_requise=1 cause=donnees-invalides"])

            model.persistentStorageAvailable = false
            PageShift.reconcile(model)
            model.persistentStorageAvailable = true
            XCTAssertEqual(lastRoot, ["pages_reprise debut",
                                      "pages_reprise_bases_indisponibles erreur reprise_requise=1 cause=donnees-invalides"])
            XCTAssertNotNil(model.storageRecoveryError)
            assertNoLegacyDuplicate()

            // Ancien chemin réussi sans rien à défaire.
            var nothing = old
            nothing.stage = "db"
            nothing.newCount = 3
            try JSONEncoder().encode(nothing).write(to: markerURL)
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes ancien_rien=1"])
            XCTAssertFalse(journalExists(root))
            try assertUnshifted(model, doc, card)
        }
    }

    /// Constat R2 n° 5 : formes de succès produites par les **vraies** branches de la reprise (pas seulement la frontière).
    /// r8.1 point 8 (P3 « pannes au retour de la vraie préparation PDF ») : le PDF courant n'a pas le nombre de pages
    /// attendu, la **vraie** préparation (`buildPDF`) lève ; retrait et restauration. Avant tout journal : E et J faux,
    /// `F_preparation` avec la cause de l'erreur reçue, aucun journal, refus produit relancé tel quel.
    func testL10RealPreparationFailureForRemovalAndRestoration() async throws {
        for family in ["retrait", "restauration"] {
            try await withFixture { model, doc, root in
                _ = try seed(model, doc)
                var current = doc
                if family == "restauration" {
                    try await PageShift.removePages(model, document: doc, pages: [0])
                    XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
                    current = try XCTUnwrap(model.database.document(id: doc.id))
                }
                try writePDF(model.storage.url(for: current.id), pages: current.pageCount + 1)
                var passed = false
                PageShift.checkpoint = { if $0 == "build.after" { passed = true } }
                defer { PageShift.checkpoint = nil }
                var thrown: Error?
                do {
                    if family == "retrait" {
                        try await PageShift.removePages(model, document: current, pages: [0])
                    } else {
                        try await PageShift.restorePages(model, document: current, archiveId: try archiveId(model, doc))
                    }
                } catch { thrown = error }
                let error = try XCTUnwrap(thrown, "\(family) : la vraie préparation lève") as NSError
                XCTAssertFalse(passed, "\(family) : panne au retour de buildPDF, avant build.after")
                // Attendu indépendant (annexe B, garde de `buildPDF`) : texte exact et cause réduite `autre#1`.
                XCTAssertEqual(error.domain, "Kyokasho.PageShift")
                XCTAssertEqual(error.code, 1)
                XCTAssertEqual(error.localizedDescription, "Le PDF du document a changé : aucune modification des pages.")
                XCTAssertEqual(lastRoot, ["pages_\(family) debut", "pages_\(family)_preparation erreur cause=autre#1"], family)
                XCTAssertFalse(journalExists(root), "\(family) : aucun journal")
            }
        }
    }

    func testL10ResumeFormsFromRealBranches() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await interruptedApply(model, doc, root, at: "journal.after")
            XCTAssertEqual(lastRoot, ["pages_ajout debut", "pages_ajout_preparation erreur reprise_requise=1 \(cause(PowerLoss.simulated))"],
                           "action préparatoire")
            var p = try journal(root)
            p.version = 2
            p.cardPages = p.cardTargets?.compactMapValues { $0 }
            p.cardTargets = nil
            p.mapping = nil
            p.expectedLayoutVersion = nil
            try writeJournal(p, root)
            let restarted = try AppModel(root: root)
            let before = JourneyRecorder.shared.made.count
            for _ in 0..<3 { PageShift.reconcile(restarted) }
            XCTAssertEqual(JourneyRecorder.shared.made.count, before + 1, "une racine, puis plus de journal")
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes v2=1"])
            try verify(restarted, doc, card)
        }
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try model.database.shiftPages(documentId: doc.id, by: 2, pageCount: 4, fileSize: 9)
            try marker(root, stage: "pdf")
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes ancien_annule=1"])
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2, "retour arrière appliqué")
            XCTAssertFalse(journalExists(root))
        }
    }

    /// Journal retiré par la vraie reprise, puis la vraie synchronisation des copies lève : ni succès ni reprise requise.
    func testL10ResumeSynchronisationThrowingAfterRemoval() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(lastRoot, ["pages_retrait debut",
                                      "pages_retrait_apres_journal erreur reprise_requise=1 \(cause(PowerLoss.simulated))"],
                           "action préparatoire")
            PageShift.checkpoint = { name in
                if name == "complete.before" { try self.renameTable(model, "pageEdit", "pageEditCache") }
            }
            PageShift.reconcile(model)
            PageShift.checkpoint = nil
            let sync: Error = { do { _ = try model.database.pageEdit(id: "x"); return CancellationError() } catch { return error } }()
            try renameTable(model, "pageEditCache", "pageEdit")
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_synchronisation erreur \(cause(sync))"])
            XCTAssertFalse(journalExists(root), "journal retiré avant la synchronisation")
            XCTAssertNotNil(model.storageRecoveryError, "effet de `block` gardé")
            assertNoLegacyDuplicate()
        }
    }

    func testL10ResumeOfReplacementSucceeds() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            PageShift.reconcile(try AppModel(root: root))
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes remplacement=1"])
        }
    }

    // MARK: Drive (vrai `withDriveReplacement`, frontière de `importFromDrive`)

    func testL10DriveSuccessForms() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { 1 },
                           ["drive_import debut", "drive_import succes identique=1"])
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }, ["drive_import debut", "drive_import succes remplace=1"])
            XCTAssertFalse(journalExists(root))
        }
    }

    /// Cours neuf ou déjà connu par empreinte : même enchaînement que `importFromDrive` (marque E avant `perform`, puis
    /// `classify` + `finish`) autour du **vrai** `DocumentImporter.importFile`.
    func newCourseImport(_ importer: DocumentImporter, _ source: URL, driveFileId: String?,
                         thrown: ((Error) -> Void)? = nil) -> [String] {
        let index = JourneyRecorder.shared.made.count
        let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
        let context = PageMutationContext()
        context.markWrites(.importStarted)
        do {
            let r = try importer.importFile(at: source, driveFileId: driveFileId, driveRevision: driveFileId.map { _ in "1" })
            journey.finish(.returnedDrive(.classify(hadExisting: false, isNew: r.isNew, planned: false,
                                                    completeReturned: context.completeReturned)), context: context)
        } catch {
            thrown?(error)
            journey.finish(.thrown(error), context: context)
        }
        return JourneyRecorder.shared.root(index)
    }

    /// Vrai importeur : cours neuf, puis déjà présent par empreinte (formes seulement ; la panne après écriture de la
    /// révision est prouvée par `testL10DriveDirectImportFailureAfterRevisionWrite`, sur la branche directe de l'app).
    func testL10DriveRealImporterForms() async throws {
        try await withFixture { model, doc, root in
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let source = root.appendingPathComponent("drive-neuf.pdf")
            try writePDF(source, pages: 3)
            let index = JourneyRecorder.shared.made.count
            XCTAssertEqual(newCourseImport(importer, source, driveFileId: nil), ["drive_import debut", "drive_import succes nouveau=1"])
            XCTAssertEqual(newCourseImport(importer, source, driveFileId: nil), ["drive_import debut", "drive_import succes deja_present=1"])
            XCTAssertEqual(JourneyRecorder.shared.made.count, index + 2)
            assertJ(index, proof: nil, observation: nil, attested: false)
            assertJ(index + 1, proof: nil, observation: nil, attested: false)
            XCTAssertFalse(journalExists(root))
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// Pose (ou retire) un déclencheur SQL qui fait échouer la vraie écriture visée, sans toucher au code de l'app.
    func failWrites(_ model: AppModel, on statement: String?, table: String = "document") throws {
        try model.database.writer.write { db in
            try db.execute(sql: "DROP TRIGGER IF EXISTS essaiPanne")
            if let statement {
                try db.execute(sql: "CREATE TRIGGER essaiPanne BEFORE \(statement) ON \(table) BEGIN SELECT RAISE(ABORT, 'essai'); END")
            }
        }
    }

    /// Constat R2 passage 2 n° 5 : les deux chemins de production **sans** montage hybride. Cours neuf : même
    /// enchaînement que `importFromDrive` (E avant `perform`, vrai `importFile`, pas de `withDriveReplacement`), panne
    /// réelle dans l'importeur. Cours existant, même PDF : vrai `replace` (empreinte = identifiant) dans le vrai
    /// `withDriveReplacement` sans plan — succès `identique=1`, puis panne réelle de l'écriture de la révision.
    func testL10DriveProductionPathsWithRealImporterFailures() async throws {
        try await withFixture { model, _, root in
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let source = root.appendingPathComponent("drive-cours.pdf")
            try writePDF(source, pages: 3)
            let id = try DocumentImporter.sha256(of: source)

            try failWrites(model, on: "INSERT")
            var inserted: Error?
            let failed = newCourseImport(importer, source, driveFileId: "fichier-drive") { inserted = $0 }
            try failWrites(model, on: nil)
            let insertError = try XCTUnwrap(inserted, "panne réelle de l'insertion")
            XCTAssertNotEqual(cause(insertError), "cause=donnees-invalides")
            XCTAssertEqual(failed, ["drive_import debut", "drive_import_apres_import erreur \(cause(insertError))"])
            XCTAssertNil(try model.database.document(id: id), "rien en base")

            XCTAssertEqual(newCourseImport(importer, source, driveFileId: "fichier-drive"),
                           ["drive_import debut", "drive_import succes nouveau=1"])
            let copy = root.appendingPathComponent("drive-meme.pdf")
            try FileManager.default.copyItem(at: source, to: copy)
            assertRoot(await driveImport(model, documentId: id, replacement: nil) {
                try importer.replace(documentId: id, withFileAt: copy, driveRevision: "rév. 8", replacingInto: id)
            }, ["drive_import debut", "drive_import succes identique=1"])
            XCTAssertEqual(try model.database.document(id: id)?.driveRevision, "rév. 8")

            try failWrites(model, on: "UPDATE")
            var real: Error?
            let got = await driveImport(model, documentId: id, replacement: nil) { () -> LibraryDocument in
                do { return try importer.replace(documentId: id, withFileAt: copy, driveRevision: "rév. 9", replacingInto: id) }
                catch { real = error; throw error }
            }
            try failWrites(model, on: nil)
            let realError = try XCTUnwrap(real, "panne réelle dans replace")
            assertRoot(got, ["drive_import debut", "drive_import_apres_import erreur \(cause(realError))"])
            XCTAssertEqual(try model.database.document(id: id)?.driveRevision, "rév. 8", "révision non écrite")
            XCTAssertFalse(journalExists(root))
            XCTAssertTrue(legacyLines.isEmpty)
        }
    }

    func testL10DriveGuards() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            model.openDocumentId = doc.id
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { 1 },
                           ["drive_import debut", "drive_import_document_ouvert refus"])
            model.openDocumentId = nil
            // Garde composée après l'attente : document ouvert prioritaire, même avec une lecture IA.
            model.onDrain = { model.openDocumentId = doc.id; AITaskCenter.shared.jobs = [.init(key: doc.id)] }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { 1 },
                           ["drive_import debut", "drive_import_document_ouvert refus"])
            model.openDocumentId = nil
            model.onDrain = { AITaskCenter.shared.jobs = [.init(key: doc.id)] }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { 1 },
                           ["drive_import debut", "drive_import_lecture_ia refus"])
            model.onDrain = nil
            AITaskCenter.shared.jobs = []
            LibraryBackupService.inProgress = true
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { 1 },
                           ["drive_import debut", "drive_import_sauvegarde_en_cours refus"])
            LibraryBackupService.inProgress = false
            try Data("étranger".utf8).write(to: markerURL)
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { 1 },
                           ["drive_import debut", "drive_import_operation_en_cours refus"])
            try FileManager.default.removeItem(at: markerURL)
        }
    }

    func testL10DriveFailuresByPhase() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let loss = cause(PowerLoss.simulated)
            assertRoot(await driveImport(model, documentId: doc.id, replacement: nil) { throw PowerLoss.simulated },
                           ["drive_import debut", "drive_import_apres_import erreur \(loss)"])
            let (plan, _) = try replacementPlan(root, pages: 3)
            // `journal.after` : notre journal retiré (document d'origine encore là) → J faux, aucun compteur.
            PageShift.checkpoint = { name in if name == "journal.after" { throw PowerLoss.simulated } }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) { 1 },
                           ["drive_import debut", "drive_import_preparation erreur \(loss)"])
            PageShift.checkpoint = nil
            XCTAssertFalse(journalExists(root))
            // Même chose, retrait qui échoue vraiment : notre marqueur reste, J vrai.
            PageShift.checkpoint = { name in if name == "journal.after" { throw PowerLoss.simulated } }
            let hook = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) { 1 },
                           ["drive_import debut", "drive_import_preparation erreur reprise_requise=1 \(loss)"])
            PageShift.checkpoint = nil
            PageShift.fault = nil
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertTrue(steps.contains("remplacement_journal_non_retire"), "E3 indépendant gardé")
            XCTAssertNil(model.storageRecoveryError, "pas de `block` : ancien document présent")
            try FileManager.default.removeItem(at: markerURL)
            // Après le retour de `save` : phase journal.
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) { throw PowerLoss.simulated },
                           ["drive_import debut", "drive_import_apres_journal erreur \(loss)"])
            XCTAssertFalse(journalExists(root))
        }
    }

    func testL10DriveUnconfirmedFinalisation() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let marker = markerURL
            // Journal corrompu sur place (même fichier) : retour normal sans finalisation, J vrai.
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) {
                let handle = try FileHandle(forWritingTo: marker)
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: Data("{".utf8))
                try handle.close()
            }, ["drive_import debut", "drive_import_finalisation_non_confirmee erreur reprise_requise=1 cause=inconnue"])
            try FileManager.default.removeItem(at: marker)
            // Journal disparu : même étape, aucun compteur.
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) {
                try FileManager.default.removeItem(at: marker)
            }, ["drive_import debut", "drive_import_finalisation_non_confirmee erreur cause=inconnue"])
            // Remplacé par un journal d'un autre fichier : numéro différent, non attesté.
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) {
                try Data("{".utf8).write(to: marker, options: .atomic)
            }, ["drive_import debut", "drive_import_finalisation_non_confirmee erreur cause=inconnue"])
            try FileManager.default.removeItem(at: marker)
        }
    }

    /// Vraie garde « PDF indisponible » de `completeReplacement`, atteinte par le `complete` privé : avec contexte,
    /// aucune ligne héritée et l'issue de phase de la racine ; sans contexte (appel direct), la ligne héritée reste.
    func testL10SuspendedReplacementLineOnlyWithoutContext() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let source = plan.source
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) {
                try FileManager.default.removeItem(at: source)
            }, ["drive_import debut", "drive_import_apres_journal erreur cause=autre#1"])
            assertNoLegacyDuplicate()
            XCTAssertFalse(journalExists(root))

            let (plan2, _) = try replacementPlan(root, pages: 3)
            let source2 = plan2.source
            let count = JourneyRecorder.shared.made.count
            await assertThrowsAsync({ try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan2) {
                try FileManager.default.removeItem(at: source2)
            } })
            XCTAssertEqual(legacyLines.filter { $0.contains("Remplacement suspendu") }.count, 1, "ligne héritée sans contexte")
            XCTAssertEqual(JourneyRecorder.shared.made.count, count, "aucune racine hors `importFromDrive`")
            XCTAssertNotNil(try model.database.document(id: doc.id), "ancienne version conservée")
        }
    }

    /// Cas A/B (inventaire Codex) : A franchit la garde puis attend ; B écrit son journal et le laisse à `database.after` ;
    /// A échoue à `journal.before` et son retrait échoue : `W` de A absent, J non attesté malgré le marqueur de B.
    func testL10DriveInterleavingDoesNotAttributeAnotherJournal() async throws {
        try await withFixture { model, docA, root in
            _ = try seed(model, docA)
            let docB = LibraryDocument(id: "document-b", title: "B", originalFileName: "b.pdf", pageCount: 2, fileSize: 1)
            try model.database.save(docB)
            try writePDF(model.storage.url(for: docB.id), pages: 2)
            let (planA, _) = try replacementPlan(root, pages: 3)
            let (planB, newB) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(docB.id, planB.newDocumentId)
            defer { modesDone() }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let loss = cause(PowerLoss.simulated)
            let start = JourneyRecorder.shared.made.count
            var numberB: PageJournalProof?, bytesB: Data?
            var linesB: [String] = []
            model.onDrain = {
                model.onDrain = nil
                PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                linesB = await self.driveImport(model, documentId: docB.id, replacement: planB) {
                    try importer.replace(documentId: docB.id, withFileAt: newB, driveRevision: "rév. 2",
                                         replacingInto: planB.newDocumentId, asideCorrections: PageShift.asideCorrections)
                }
                // Point maîtrisé : B a fini (journal gardé), A n'a pas encore repris.
                numberB = try? self.markerNumber()
                bytesB = try? Data(contentsOf: self.markerURL)
                PageShift.checkpoint = { name in if name == "journal.before" { throw PowerLoss.simulated } }
            }
            let journalB: Data
            let hook = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
            let linesA = await driveImport(model, documentId: docA.id, replacement: planA) { 1 }
            PageShift.checkpoint = nil
            PageShift.fault = nil
            journalB = try Data(contentsOf: markerURL)
            // Racines A puis B, lues une fois closes.
            XCTAssertEqual(JourneyRecorder.shared.made.count, start + 2)
            XCTAssertEqual(linesB, ["drive_import debut", "drive_import_apres_journal erreur reprise_requise=1 \(loss)"])
            XCTAssertEqual(linesA, ["drive_import debut", "drive_import_preparation erreur \(loss)"])
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertTrue(try JSONDecoder().decode(PageShift.Pending.self, from: journalB).documentId == docB.id,
                          "le marqueur restant est celui de B")
            // W absent + numéro de B (A coupé avant son journal) : J faux pour A ; W de B + numéro de B : J vrai pour B.
            let wB = try XCTUnwrap(numberB, "numéro de B échantillonné")
            XCTAssertEqual(journalB, try XCTUnwrap(bytesB), "octets du marqueur de B conservés depuis la fin de B")
            assertJ(start, proof: nil, observation: .lu(numero: wB), attested: false)
            assertJ(start + 1, proof: wB, observation: .lu(numero: wB), attested: true)
        }
    }

    // MARK: Drive : entrelacements sur le vrai `PageShift` (contrat § 6)

    /// B passe ses gardes pendant l'attente de A puis se gare dans sa propre attente ; A écrit son journal ; l'opération
    /// de A relâche B (qui écrit le sien **par-dessus** et mène `operationB`), attend `resumeA` (par défaut : la fin de
    /// B), puis exécute `operationA`. Le point de contrôle est remis à `nil` quand B finit.
    func interleave(_ model: AppModel, docA: LibraryDocument, planA: PageShift.DriveReplacement,
                    docB: LibraryDocument, planB: PageShift.DriveReplacement, resumeA: Latch? = nil,
                    beforeRelease: @escaping () -> Void = {},
                    operationA: @escaping () async throws -> Int = { 1 },
                    operationB: @escaping () async throws -> Int) async -> (a: [String], b: () async -> [String]) {
        let parked = Latch(), release = Latch(), doneB = Latch()
        var linesB: [String] = []
        model.onDrain = {
            model.onDrain = { model.onDrain = nil; parked.open(); await release.wait() }
            Task { @MainActor in
                linesB = await self.driveImport(model, documentId: docB.id, replacement: planB, operation: operationB)
                PageShift.checkpoint = nil
                doneB.open()
            }
            await parked.wait()
        }
        let linesA = await driveImport(model, documentId: docA.id, replacement: planA) {
            beforeRelease() // journal de A écrit, B encore garé : point maîtrisé par la fixture
            release.open()
            await (resumeA ?? doneB).wait()
            return try await operationA()
        }
        return (linesA, { await doneB.wait(); return linesB })
    }

    func secondDocument(_ model: AppModel) throws -> LibraryDocument {
        let docB = LibraryDocument(id: "document-b", title: "B", originalFileName: "b.pdf", pageCount: 2, fileSize: 1)
        try model.database.save(docB)
        try writePDF(model.storage.url(for: docB.id), pages: 2)
        return docB
    }

    /// B écrit après A et lève à `database.after` (bascule SQL faite, journal de B gardé) ; A appelle `complete`, qui
    /// finit le journal de B : retour normal de A **non confirmé**, jamais `remplace=1`, aucun compteur pour A.
    func testL10DriveCompletingAnotherTransactionIsNotConfirmed() async throws {
        try await withFixture { model, docA, root in
            _ = try seed(model, docA)
            let docB = try secondDocument(model)
            let (planA, _) = try replacementPlan(root, pages: 3)
            let (planB, newB) = try replacementPlan(root, pages: 5)
            let modesDone = trackModeKeys(docB.id, planB.newDocumentId)
            defer { modesDone() }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let loss = cause(PowerLoss.simulated)
            let (a, finishB) = await interleave(model, docA: docA, planA: planA, docB: docB, planB: planB) {
                _ = try importer.replace(documentId: docB.id, withFileAt: newB, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId, asideCorrections: PageShift.asideCorrections)
                PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                return 1
            }
            let b = await finishB()
            XCTAssertEqual(b, ["drive_import debut", "drive_import_apres_journal erreur reprise_requise=1 \(loss)"])
            XCTAssertEqual(a, ["drive_import debut", "drive_import_finalisation_non_confirmee erreur cause=inconnue"])
            // Effets produits inchangés : A a fini le journal de B (course métier non corrigée par L10).
            XCTAssertFalse(journalExists(root))
            XCTAssertNil(try model.database.document(id: docB.id))
            XCTAssertEqual(try model.database.document(id: planB.newDocumentId)?.pageCount, 5)
            XCTAssertEqual(try model.database.document(id: docA.id)?.pageCount, 2, "A n'a rien basculé")
            assertNoLegacyDuplicate()
        }
    }

    /// B garé dans `operation` **avant** sa bascule SQL (ancienne ligne de B en base), nouveau PDF de B absent ; A appelle
    /// `complete` sur le journal de B et tombe sur la garde PDF : erreur de phase de A, ni `pdf_absent`, ni ligne
    /// héritée, ni constat tiré du retrait du journal de B (observé par A après ses propres branches).
    func testL10DriveReachingAnotherJournalsMissingPDF() async throws {
        try await withFixture { model, docA, root in
            _ = try seed(model, docA)
            let docB = try secondDocument(model)
            let (planA, _) = try replacementPlan(root, pages: 3)
            let (planB, newB) = try replacementPlan(root, pages: 5)
            let resumeA = Latch(), resumeB = Latch()
            let (a, finishB) = await interleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                resumeA: resumeA) {
                try FileManager.default.removeItem(at: newB)
                resumeA.open()
                await resumeB.wait()
                return 1
            }
            XCTAssertEqual(a, ["drive_import debut", "drive_import_apres_journal erreur cause=autre#1"])
            XCTAssertFalse(journalExists(root), "la garde PDF a retiré le journal de B")
            resumeB.open()
            let b = await finishB()
            XCTAssertEqual(b, ["drive_import debut", "drive_import_finalisation_non_confirmee erreur cause=inconnue"])
            XCTAssertEqual(try model.database.document(id: docB.id)?.pageCount, 2, "ancienne version de B conservée")
            XCTAssertEqual(try model.database.document(id: docA.id)?.pageCount, 2)
            assertNoLegacyDuplicate()
        }
    }

    /// A a écrit (`W` présent) puis B écrit par-dessus et garde son journal ; l'opération de A lève et le retrait de A
    /// échoue : le marqueur restant (celui de B) a un autre numéro → J **non attesté**, aucun compteur pour A.
    func testL10DriveOwnProofReplacedByAnotherMarkerIsNotAttested() async throws {
        try await withFixture { model, docA, root in
            _ = try seed(model, docA)
            let docB = try secondDocument(model)
            let (planA, _) = try replacementPlan(root, pages: 3)
            let (planB, newB) = try replacementPlan(root, pages: 5)
            let modesDone = trackModeKeys(docB.id, planB.newDocumentId)
            defer { modesDone() }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let loss = cause(PowerLoss.simulated)
            let start = JourneyRecorder.shared.made.count
            // r8.1 point 8 (P2.4) : numéro et octets du marqueur échantillonnés par la fixture, avant de relâcher l'autre
            // tentative : celui de A juste après son journal (B garé), celui de B juste après le sien (A en attente).
            var numberA: PageJournalProof?, numberB: PageJournalProof?, bytesA: Data?, bytesB: Data?
            let (a, finishB) = await interleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                beforeRelease: {
                numberA = try? self.markerNumber()
                bytesA = try? Data(contentsOf: self.markerURL)
            }, operationA: {
                _ = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
                throw PowerLoss.simulated
            }) {
                numberB = try? self.markerNumber()
                bytesB = try? Data(contentsOf: self.markerURL)
                _ = try importer.replace(documentId: docB.id, withFileAt: newB, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId, asideCorrections: PageShift.asideCorrections)
                PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                return 1
            }
            PageShift.fault = nil
            let b = await finishB()
            let wA = try XCTUnwrap(numberA, "W de A échantillonné"), wB = try XCTUnwrap(numberB, "numéro de B échantillonné")
            XCTAssertNotEqual(wA, wB, "B a remplacé le marqueur de A")
            XCTAssertNotEqual(bytesA, bytesB)
            // W de A + numéro de B : J faux pour A ; W de B + numéro de B : J vrai pour B.
            assertJ(start, proof: wA, observation: .lu(numero: wB), attested: false)
            assertJ(start + 1, proof: wB, observation: .lu(numero: wB), attested: true)
            XCTAssertEqual(try Data(contentsOf: markerURL), bytesB, "octets du marqueur de B conservés")
            XCTAssertEqual(b, ["drive_import debut", "drive_import_apres_journal erreur reprise_requise=1 \(loss)"])
            XCTAssertEqual(a, ["drive_import debut", "drive_import_apres_journal erreur \(loss)"])
            XCTAssertTrue(journalExists(root), "marqueur de B gardé")
            XCTAssertEqual(try JSONDecoder().decode(PageShift.Pending.self, from: Data(contentsOf: markerURL)).documentId,
                           docB.id)
        }
    }
}

/// Contrat r8 § 6 bis, P2/P3 : essais nommés **NOUVEAUX** et renforcés. Chaque racine est lue sur **son** récepteur
/// (P2.2), avec le nombre exact d'objets attendus ; J est comparé à une attente posée **par la fixture** (P2.4 : numéro
/// de fichier du marqueur échantillonné aux points qu'elle maîtrise), jamais relu après les fins.
extension PageShiftRecoveryTests {
    /// Numéro de fichier du marqueur, échantillonné par la fixture.
    func markerNumber(file: StaticString = #filePath, line: UInt = #line) throws -> PageJournalProof {
        let n = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: markerURL.path)[.systemFileNumber] as? NSNumber,
                              file: file, line: line)
        return PageJournalProof(n.uint64Value)
    }

    /// Capture P2.1 de la racine `i` contre l'attente de la fixture.
    func assertJ(_ i: Int, proof: PageJournalProof?, observation: PageJournalObservation?, attested: Bool,
                 file: StaticString = #filePath, line: UInt = #line) {
        let c = JourneyRecorder.shared.capture(i, file: file, line: line)
        XCTAssertNotNil(c, "capture de finish", file: file, line: line)
        XCTAssertEqual(c?.proof, proof, "W", file: file, line: line)
        XCTAssertEqual(c?.observation, observation, "observation", file: file, line: line)
        XCTAssertEqual(c?.journalAttested, attested, "J", file: file, line: line)
    }

    /// Nouvelles racines depuis `index` : nombre exact exigé, lues une fois closes.
    func newRoots(since index: Int, _ count: Int, file: StaticString = #filePath, line: UInt = #line) -> [[String]] {
        XCTAssertEqual(JourneyRecorder.shared.made.count - index, count, "objets créés", file: file, line: line)
        return (index..<JourneyRecorder.shared.made.count).map { JourneyRecorder.shared.root($0, file: file, line: line) }
    }

    func readError(_ body: () throws -> Void) -> Error? {
        do { try body(); return nil } catch { return error }
    }

    // MARK: Drive : insertion refusée sans marqueur (P3 ligne 3)

    func testL10DriveGuardsInsertionRefusedWithoutMarker() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let index = JourneyRecorder.shared.made.count
            var lines: [String] = []
            try await effectHolding(model, doc.id) {
                XCTAssertFalse(self.journalExists(root), "aucun marqueur : seule la réservation refuse")
                lines = await self.driveImport(model, documentId: doc.id, replacement: nil) { 1 }
            }
            XCTAssertEqual(lines, ["drive_import debut", "drive_import_operation_en_cours refus"])
            XCTAssertEqual(newRoots(since: index + 1, 0), [], "le porteur (sans contexte) n'ouvre aucune racine")
            assertJ(index, proof: nil, observation: nil, attested: false)
            XCTAssertTrue(legacyLines.isEmpty)
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Pages : journal apparu à `build.after` (P3 ligne 5)

    func testL10GuardsAfterWaitJournalAppearedAtBuildAfter() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let index = JourneyRecorder.shared.made.count
            PageShift.checkpoint = { name in if name == "build.after" { try self.marker(root, stage: "cards") } }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            PageShift.checkpoint = nil
            XCTAssertEqual(newRoots(since: index, 1), [["pages_retrait debut", "pages_retrait_occupe_apres_preparation refus"]])
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2, "rien modifié")
            XCTAssertTrue(legacyLines.isEmpty)
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Gardes de données : bases indisponibles par famille (P3 ligne 6)

    func testL10DataGuardsBasesUnavailableForAdditionAndRestoration() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 4)
            var index = JourneyRecorder.shared.made.count
            model.persistentStorageAvailable = false
            await assertThrowsAsync({ try await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4) })
            model.persistentStorageAvailable = true
            XCTAssertEqual(newRoots(since: index, 1),
                           [["pages_ajout debut", "pages_ajout_bases_indisponibles erreur cause=donnees-invalides"]])
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            index = JourneyRecorder.shared.made.count
            model.persistentStorageAvailable = false
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) })
            model.persistentStorageAvailable = true
            XCTAssertEqual(newRoots(since: index, 1),
                           [["pages_restauration debut", "pages_restauration_bases_indisponibles erreur cause=donnees-invalides"]])
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 1, "rien restauré")
            XCTAssertFalse(journalExists(root))
            XCTAssertTrue(legacyLines.isEmpty)
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Annulation (P3 lignes 9 et 10)

    /// Drive : tâche annulée avant tout effet → contrôle admissible, `annule`, rien écrit.
    func testL10DriveCancellationBeforeEffects() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let index = JourneyRecorder.shared.made.count
            let task = Task { @MainActor in
                await self.driveImport(model, documentId: doc.id, replacement: plan) { 1 }
            }
            task.cancel()
            let lines = await task.value
            XCTAssertEqual(lines, ["drive_import debut", "drive_import_preparation annule"])
            XCTAssertEqual(JourneyRecorder.shared.made.count, index + 1)
            // Point de collecte Drive (`catch` de `withDriveReplacement`) atteint : lecture sans marqueur, J faux attesté.
            assertJ(index, proof: nil, observation: .dejaAbsent, attested: false)
            XCTAssertFalse(journalExists(root))
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2)
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// `CancellationError` à `journal.after` : Pages — J vrai (`W` = numéro du marqueur échantillonné au point),
    /// `F_preparation` `inconnue` `reprise_requise=1` ; Drive — retrait réussi, J faux (`.retire`), `erreur … inconnue`.
    func testL10CancellationAtJournalAfterPagesAndDrive() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            var sampled: PageJournalProof?
            var index = JourneyRecorder.shared.made.count
            PageShift.checkpoint = { name in
                if name == "journal.after" { sampled = try self.markerNumber(); throw CancellationError() }
            }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            PageShift.checkpoint = nil
            XCTAssertEqual(newRoots(since: index, 1),
                           [["pages_retrait debut", "pages_retrait_preparation erreur reprise_requise=1 cause=inconnue"]])
            let w = try XCTUnwrap(sampled)
            assertJ(index, proof: w, observation: .lu(numero: w), attested: true)
            XCTAssertTrue(journalExists(root))
            assertNoLegacyDuplicate()
            PageShift.reconcile(model)
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise succes v3=1"], "reprise du journal laissé")

            let (plan, _) = try replacementPlan(root, pages: 3)
            index = JourneyRecorder.shared.made.count
            sampled = nil
            PageShift.checkpoint = { name in
                if name == "journal.after" { sampled = try self.markerNumber(); throw CancellationError() }
            }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) { 1 },
                       ["drive_import debut", "drive_import_preparation erreur cause=inconnue"])
            PageShift.checkpoint = nil
            assertJ(index, proof: try XCTUnwrap(sampled), observation: .retire, attested: false)
            XCTAssertFalse(journalExists(root))
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Drive : `journal.after` et retrait refusé ; retrait déjà absent (P3 lignes 13 et 14)

    func testL10DriveJournalAfterRemovalRefusedKeepsItsProof() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let loss = cause(PowerLoss.simulated)
            var sampled: PageJournalProof?
            let index = JourneyRecorder.shared.made.count
            PageShift.checkpoint = { name in
                if name == "journal.after" { sampled = try self.markerNumber(); throw PowerLoss.simulated }
            }
            let hook = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) { 1 },
                       ["drive_import debut", "drive_import_preparation erreur reprise_requise=1 \(loss)"])
            PageShift.checkpoint = nil
            PageShift.fault = nil
            let w = try XCTUnwrap(sampled)
            assertJ(index, proof: w, observation: .lu(numero: w), attested: true)
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertEqual(steps, ["remplacement_journal_non_retire"], "repli E3 indépendant gardé")
            XCTAssertNil(model.storageRecoveryError, "pas de `block` : ancien document présent")
            XCTAssertEqual(try markerNumber(), w, "marqueur de cette tentative gardé")
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// Drive avec le vrai contexte : marqueur retiré dans le crochet `remplacement.retrait_journal` → `.dejaAbsent`,
    /// J faux, aucun compteur, aucun repli de retrait.
    func testL10DriveJournalAlreadyGoneIsSilentWithContext() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let loss = cause(PowerLoss.simulated)
            var sampled: PageJournalProof?
            let marker = markerURL
            let index = JourneyRecorder.shared.made.count
            PageShift.checkpoint = { name in
                if name == "journal.after" { sampled = try self.markerNumber(); throw PowerLoss.simulated }
            }
            let hook = SiteHook.install("remplacement.retrait_journal") { try FileManager.default.removeItem(at: marker) }
            assertRoot(await driveImport(model, documentId: doc.id, replacement: plan) { 1 },
                       ["drive_import debut", "drive_import_preparation erreur \(loss)"])
            PageShift.checkpoint = nil
            PageShift.fault = nil
            assertJ(index, proof: try XCTUnwrap(sampled), observation: .dejaAbsent, attested: false)
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertTrue(steps.isEmpty, "aucun repli de retrait")
            XCTAssertFalse(journalExists(root))
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// Reprise, PDF Drive absent, marqueur retiré au crochet : `.dejaAbsent` adopté, J faux.
    func testL10ResumeJournalAlreadyGoneAdoptsTheKnownRemoval() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            try FileManager.default.removeItem(at: plan.source)
            let w = try markerNumber()
            let marker = markerURL
            let hook = SiteHook.install("reprise.retrait_journal") { try FileManager.default.removeItem(at: marker) }
            let restarted = try AppModel(root: root)
            let index = JourneyRecorder.shared.made.count
            PageShift.reconcile(restarted)
            PageShift.fault = nil
            XCTAssertEqual(newRoots(since: index, 1), [["pages_reprise debut", "pages_reprise_pdf_absent erreur cause=autre#1"]])
            assertJ(index, proof: w, observation: .dejaAbsent, attested: false)
            XCTAssertEqual(hook.count("reprise.retrait_journal"), 1)
            XCTAssertTrue(steps.isEmpty)
            assertNoLegacyDuplicate()
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Brouillons : lecture levée en restauration et en ajout (P3 ligne 15)

    func testL10Site5ReadFailureForRestorationAndAddition() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            var index = JourneyRecorder.shared.made.count
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(newRoots(since: index, 1), [["pages_retrait debut", "pages_retrait succes pages=1"]], "préparation")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            let injected = cocoa(NSFileReadNoPermissionError)
            index = JourneyRecorder.shared.made.count
            var hook = SiteHook.install("brouillons.lecture") { throw injected }
            var thrown: Error?
            do { try await PageShift.restorePages(model, document: removed, archiveId: archive) } catch { thrown = error }
            PageShift.fault = nil
            XCTAssertEqual(hook.count("brouillons.lecture"), 1)
            XCTAssertEqual((thrown as NSError?)?.localizedDescription,
                           "Le fichier des brouillons de notes est illisible : rien n'est modifié.", "message produit exact")
            XCTAssertEqual(newRoots(since: index, 1),
                           [["pages_restauration debut", "pages_restauration_brouillons_illisibles erreur \(cause(injected))"]])
            XCTAssertTrue(steps.isEmpty, "repli brouillons retiré : l'issue E4 le remplace")
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 1, "rien restauré")

            // Ajout : l'insertion n'est pas bloquée ; succès E4 inchangé et repli E3 exact.
            let current = try XCTUnwrap(model.database.document(id: doc.id))
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 3)
            index = JourneyRecorder.shared.made.count
            hook = SiteHook.install("brouillons.lecture") { throw injected }
            _ = try await PageShift.apply(model, document: current, merged: merged, offset: 2, newCount: 3)
            PageShift.fault = nil
            XCTAssertEqual(hook.count("brouillons.lecture"), 1)
            XCTAssertEqual(newRoots(since: index, 1), [["pages_ajout debut", "pages_ajout succes pages=3"]])
            assertFallback("brouillons_lecture", cause: .from(injected), documentId: doc.id)
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Reprises (P3 lignes 22 à 24)

    /// Synchronisation qui lève **sans journal** : zéro racine, `block` E3 gardé, identifiant ouvert non nul avant.
    func testL10ResumeWithoutJournalSyncFailureOpensNoRoot() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertNoThrow(try archiveId(model, doc), "vraie copie de restauration")
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
            XCTAssertFalse(journalExists(root))
            model.openDocumentId = doc.id
            try renameTable(model, "pageEdit", "pageEditCache")
            let sync = try XCTUnwrap(readError { _ = try model.database.pageEdit(id: "x") })
            DiagnosticRecorder.shared.reset()
            let index = JourneyRecorder.shared.made.count
            PageShift.reconcile(model)
            let opened = model.openDocumentId
            try renameTable(model, "pageEditCache", "pageEdit")
            XCTAssertEqual(JourneyRecorder.shared.made.count, index, "sans journal : aucune racine")
            XCTAssertNil(opened, "effet de `block` : document fermé")
            XCTAssertEqual(legacyLines, ["modification des pages à reprendre : \(DiagnosticCause.from(sync).text)"],
                           "ligne `block` gardée hors racine")
            XCTAssertEqual(model.storageRecoveryError,
                           "La modification des pages doit être reprise avant de continuer. " + sync.localizedDescription)
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// L2 (P4) : la fabrique **existante** crée la vraie racine puis retire le marqueur, après le test de présence et
    /// avant `W` et la lecture : `pages_reprise_journal_illisible` à la cause exacte, `W` absent, `.dejaAbsent`.
    func testL10ResumeReadFailureWithMarkerGone() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try marker(root, stage: "cards")
            let marker = markerURL
            let read = try XCTUnwrap(readError {
                _ = try Data(contentsOf: root.appendingPathComponent("absent-\(UUID().uuidString).json"))
            })
            let inner = PageShift.makeJourney
            PageShift.makeJourney = { zone, step in
                let j = inner(zone, step)
                try? FileManager.default.removeItem(at: marker)
                return j
            }
            let index = JourneyRecorder.shared.made.count
            PageShift.reconcile(model)
            PageShift.makeJourney = inner
            XCTAssertEqual(newRoots(since: index, 1),
                           [["pages_reprise debut", "pages_reprise_journal_illisible erreur \(cause(read))"]])
            assertJ(index, proof: nil, observation: .dejaAbsent, attested: false)
            XCTAssertNotNil(model.storageRecoveryError, "effets de `block`")
            assertNoLegacyDuplicate()
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// Même journal refusé deux fois (lancement puis « Réessayer ») : deux objets distincts, clos, octets préservés,
    /// `W` de chacun = numéro échantillonné avant la reprise.
    func testL10RepeatedRefusedResumeOpensDistinctRoots() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try marker(root, stage: "cards")
            let bytes = try Data(contentsOf: markerURL)
            let w = try markerNumber()
            let index = JourneyRecorder.shared.made.count
            model.persistentStorageAvailable = false
            PageShift.reconcile(model)
            PageShift.reconcile(model)
            model.persistentStorageAvailable = true
            let refused = ["pages_reprise debut", "pages_reprise_bases_indisponibles erreur reprise_requise=1 cause=donnees-invalides"]
            XCTAssertEqual(newRoots(since: index, 2), [refused, refused])
            XCTAssertNotIdentical(JourneyRecorder.shared.made[index].journey, JourneyRecorder.shared.made[index + 1].journey)
            assertJ(index, proof: w, observation: .lu(numero: w), attested: true)
            assertJ(index + 1, proof: w, observation: .lu(numero: w), attested: true)
            XCTAssertEqual(try Data(contentsOf: markerURL), bytes, "octets préservés")
            assertNoLegacyDuplicate()
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    // MARK: Drive : branche directe après écriture de la révision ; vrai plan qui échoue (P3 lignes 27 et 30)

    /// Même frontière que l'app (`markWrites(.importStarted)` **avant** `perform()`), vrai `importFile` direct sans
    /// `withDriveReplacement` (aucun cours n'a ce `driveFileId`, PDF connu par empreinte et non lié), panne après son
    /// retour ; `driveFileId` et révision relus.
    func testL10DriveDirectImportFailureAfterRevisionWrite() async throws {
        try await withFixture { model, _, root in
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let source = root.appendingPathComponent("drive-connu.pdf")
            try writePDF(source, pages: 3)
            let id = try DocumentImporter.sha256(of: source)
            _ = try importer.importFile(at: source)
            XCTAssertNil(try model.database.document(id: id)?.driveFileId, "PDF connu, non lié")
            XCTAssertTrue(try model.database.allDocuments().allSatisfy { $0.driveFileId != "fichier-drive" })
            let index = JourneyRecorder.shared.made.count
            let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
            let context = PageMutationContext()
            context.markWrites(.importStarted)
            do {
                _ = try importer.importFile(at: source, driveFileId: "fichier-drive", driveRevision: "rév. 7")
                throw PowerLoss.simulated
            } catch {
                journey.finish(.thrown(error), context: context)
            }
            XCTAssertEqual(newRoots(since: index, 1),
                           [["drive_import debut", "drive_import_apres_import erreur \(cause(PowerLoss.simulated))"]])
            assertJ(index, proof: nil, observation: nil, attested: false)
            let stored = try XCTUnwrap(model.database.document(id: id))
            XCTAssertEqual(stored.driveFileId, "fichier-drive")
            XCTAssertEqual(stored.driveRevision, "rév. 7", "révision écrite avant la panne")
            XCTAssertFalse(journalExists(root))
            JourneyRecorder.shared.assertAllConsumed()
        }
    }

    /// Le **vrai** `planDriveReplacement` lève avant tout import : racine ouverte avant le plan (comme l'app), étape de
    /// préparation, cause du plan, rien importé.
    func testL10DrivePlanFailureBeforeImport() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let source = root.appendingPathComponent("drive.pdf")
            try Data("pas un PDF : octets lisibles".utf8).write(to: source)
            let documents = try model.database.allDocuments().count
            let index = JourneyRecorder.shared.made.count
            let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
            let context = PageMutationContext()
            var planError: Error?
            do {
                _ = try PageShift.planDriveReplacement(source: source, current: doc, driveRevision: "rév. 2")
            } catch {
                planError = error
                journey.finish(.thrown(error), context: context)
            }
            let e = try XCTUnwrap(planError as? ImportError)
            XCTAssertEqual(e, .notAPDF)
            XCTAssertEqual(newRoots(since: index, 1), [["drive_import debut", "drive_import_preparation erreur \(cause(e))"]])
            XCTAssertEqual(try model.database.allDocuments().count, documents, "aucun import")
            XCTAssertFalse(journalExists(root))
            JourneyRecorder.shared.assertAllConsumed()
        }
    }
}

/// Verrou à ouverture unique pour ordonner deux tâches du `MainActor` sans attente active.
@MainActor final class Latch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

private extension Data {
    func appendingGarbage() -> Data { self + Data("altéré".utf8) }
}

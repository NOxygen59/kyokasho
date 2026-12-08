// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
import OCRKit
import PDFKit
import ReaderCore
import ReviewKit
import XCTest

/// Enregistreur des racines E4 L10 du harnais : remplace `PageShift.makeJourney` pendant une fixture et garde chaque
/// objet **réellement créé** par `run` ou `reconcile`, pour vider sa file et lire `isClosed` / `extraFinishes` sur lui.
@MainActor final class JourneyRecorder {
    static let shared = JourneyRecorder()
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(DiagnosticEvent, DiagnosticLevel)] = []
        func add(_ e: DiagnosticEvent, _ l: DiagnosticLevel) { lock.withLock { stored.append((e, l)) } }
        func reset() { lock.withLock { stored.removeAll() } }
        var all: [(DiagnosticEvent, DiagnosticLevel)] { lock.withLock { stored } }
    }
    let sink = Sink()
    private(set) var made: [DiagnosticJourney] = []

    func install() {
        made = []
        sink.reset()
        let sink = self.sink
        PageShift.makeJourney = { [unowned self] zone, step in
            let j = DiagnosticJourney(zone, step, report: { e, l in sink.add(e, l) }, wants: { _ in true },
                                      now: { 0 }, memory: { nil })
            made.append(j)
            return j
        }
    }

    func uninstall() {
        PageShift.makeJourney = PageMutationJourney.center
        made = []
        sink.reset()
    }

    /// Lignes de chaque racine créée, dans l'ordre de création : `étape issue [compteurs] [cause]`.
    func roots(file: StaticString = #filePath, line: UInt = #line) -> [[String]] {
        made.indices.map { root($0, file: file, line: line) }
    }

    /// Lignes de la racine d'indice `i` seulement (les autres peuvent être encore ouvertes).
    func root(_ i: Int, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let j = made[i]
        XCTAssertTrue(j.flush(), file: file, line: line)
        XCTAssertTrue(j.isClosed, "racine close", file: file, line: line)
        XCTAssertEqual(j.extraFinishes, 0, "aucune fin en trop", file: file, line: line)
        return sink.all.filter { $0.0.op == j.op }.map { e, level in
            XCTAssertNil(e.ref, file: file, line: line)
            XCTAssertNil(e.parent, file: file, line: line)
            XCTAssertEqual(level, e.outcome == .erreur ? .erreur : .info, file: file, line: line)
            var parts = ["\(e.step)", e.outcome.rawValue]
            parts += e.counts.map { "\($0.name)=\($0.value)" }
            if e.cause != .aucune { parts.append("cause=\(e.cause.text)") }
            return parts.joined(separator: " ")
        }
    }
}

/// E4 lot L10 (`E4-L10-CONTRAT.md` r7 § 6, niveau 1 et 2) : le **vrai** `PageShift` (lien vers le fichier de l'app),
/// PDFKit, SQL et Review réels. Drive : le vrai `withDriveReplacement` avec contexte, conclu par la même frontière que
/// `importFromDrive` (`classify` + `finish`) ; `DriveViews` lui-même n'est pas exécuté ici (garde Python).
extension PageShiftRecoveryTests {
    func cause(_ error: Error) -> String { "cause=\(DiagnosticCause.from(error).text)" }
    var legacyLines: [String] { DiagnosticRecorder.shared.errors }
    var lastRoot: [String] { JourneyRecorder.shared.roots().last ?? [] }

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
            let made = Array(JourneyRecorder.shared.roots().dropFirst(before))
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
    func testL10ResumeFormsFromRealBranches() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await interruptedApply(model, doc, root, at: "journal.after")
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
    func newCourseImport(_ importer: DocumentImporter, _ source: URL, driveFileId: String?) -> [String] {
        let index = JourneyRecorder.shared.made.count
        let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
        let context = PageMutationContext()
        context.markWrites(.importStarted)
        do {
            let r = try importer.importFile(at: source, driveFileId: driveFileId, driveRevision: driveFileId.map { _ in "1" })
            journey.finish(.returnedDrive(.classify(hadExisting: false, isNew: r.isNew, planned: false,
                                                    completeReturned: context.completeReturned)), context: context)
        } catch {
            journey.finish(.thrown(error), context: context)
        }
        return JourneyRecorder.shared.root(index)
    }

    /// Constat R2 n° 5 : vrai importeur — neuf, puis déjà présent par empreinte ; puis panne **après** l'écriture réelle
    /// de la révision dans un import non journalisé → `drive_import_apres_import`, révision écrite gardée.
    func testL10DriveRealImporterFormsAndFailureAfterRevisionWrite() async throws {
        try await withFixture { model, doc, root in
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let source = root.appendingPathComponent("drive-neuf.pdf")
            try writePDF(source, pages: 3)
            XCTAssertEqual(newCourseImport(importer, source, driveFileId: nil), ["drive_import debut", "drive_import succes nouveau=1"])
            XCTAssertEqual(newCourseImport(importer, source, driveFileId: nil), ["drive_import debut", "drive_import succes deja_present=1"])
            let id = try DocumentImporter.sha256(of: source)
            XCTAssertNil(try model.database.document(id: id)?.driveFileId)
            let loss = cause(PowerLoss.simulated)
            assertRoot(await driveImport(model, documentId: id, replacement: nil) {
                _ = try importer.importFile(at: source, driveFileId: "fichier-drive", driveRevision: "rév. 7")
                throw PowerLoss.simulated
            }, ["drive_import debut", "drive_import_apres_import erreur \(loss)"])
            XCTAssertEqual(try model.database.document(id: id)?.driveRevision, "rév. 7", "révision écrite avant la panne")
            XCTAssertFalse(journalExists(root))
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
            let failed = newCourseImport(importer, source, driveFileId: "fichier-drive")
            try failWrites(model, on: nil)
            XCTAssertEqual(failed.count, 2)
            XCTAssertEqual(failed.first, "drive_import debut")
            XCTAssertTrue(failed.last?.hasPrefix("drive_import_apres_import erreur cause=") == true, "\(failed)")
            XCTAssertFalse(failed.last?.contains("donnees-invalides") == true)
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
            model.onDrain = {
                model.onDrain = nil
                PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                await self.driveImport(model, documentId: docB.id, replacement: planB) {
                    try importer.replace(documentId: docB.id, withFileAt: newB, driveRevision: "rév. 2",
                                         replacingInto: planB.newDocumentId, asideCorrections: PageShift.asideCorrections)
                }
                PageShift.checkpoint = { name in if name == "journal.before" { throw PowerLoss.simulated } }
            }
            let journalB: Data
            let hook = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
            await driveImport(model, documentId: docA.id, replacement: planA) { 1 }
            PageShift.checkpoint = nil
            PageShift.fault = nil
            journalB = try Data(contentsOf: markerURL)
            // Racines A puis B, lues une fois closes.
            let made = JourneyRecorder.shared.roots()
            XCTAssertEqual(made.count, 2)
            XCTAssertEqual(made.last, ["drive_import debut", "drive_import_apres_journal erreur reprise_requise=1 \(loss)"])
            XCTAssertEqual(made.first, ["drive_import debut", "drive_import_preparation erreur \(loss)"])
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertTrue(try JSONDecoder().decode(PageShift.Pending.self, from: journalB).documentId == docB.id,
                          "le marqueur restant est celui de B")
        }
    }

    // MARK: Drive : entrelacements sur le vrai `PageShift` (contrat § 6)

    /// B passe ses gardes pendant l'attente de A puis se gare dans sa propre attente ; A écrit son journal ; l'opération
    /// de A relâche B (qui écrit le sien **par-dessus** et mène `operationB`), attend `resumeA` (par défaut : la fin de
    /// B), puis exécute `operationA`. Le point de contrôle est remis à `nil` quand B finit.
    func interleave(_ model: AppModel, docA: LibraryDocument, planA: PageShift.DriveReplacement,
                    docB: LibraryDocument, planB: PageShift.DriveReplacement, resumeA: Latch? = nil,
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
            let (a, finishB) = await interleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                operationA: {
                _ = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
                throw PowerLoss.simulated
            }) {
                _ = try importer.replace(documentId: docB.id, withFileAt: newB, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId, asideCorrections: PageShift.asideCorrections)
                PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                return 1
            }
            PageShift.fault = nil
            let b = await finishB()
            XCTAssertEqual(b, ["drive_import debut", "drive_import_apres_journal erreur reprise_requise=1 \(loss)"])
            XCTAssertEqual(a, ["drive_import debut", "drive_import_apres_journal erreur \(loss)"])
            XCTAssertTrue(journalExists(root), "marqueur de B gardé")
            XCTAssertEqual(try JSONDecoder().decode(PageShift.Pending.self, from: Data(contentsOf: markerURL)).documentId,
                           docB.id)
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

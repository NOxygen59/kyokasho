// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import PDFKit
import OCRKit
import ReaderCore
import ReviewKit
import XCTest

/// Suppression et restauration de pages (#49, S2/S3) de bout en bout, sur le fichier produit `PageShift.swift` et un
/// conteneur synthétique : base, PDF, lectures IA, rapport, brouillons, cartes ; pannes à chaque étape ; purge.
extension PageShiftRecoveryTests {
    /// Résumé lisible de tout ce qui dépend des pages du document de test.
    func pageState(_ model: AppModel, _ doc: LibraryDocument, _ card: StudyCard) throws -> [String] {
        let folder = DocumentAnalysisService.folder.appendingPathComponent(doc.id)
        let report = try? JSONDecoder().decode(DocumentAnalysis.self,
            from: Data(contentsOf: DocumentAnalysisService.folder.appendingPathComponent(doc.id + ".json")))
        // L'observation ne doit pas émettre elle-même un diagnostic de lecture.
        let file = NoteDraftStore.shared.url(documentId: doc.id)
        let draftState: String
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: file.path, isDirectory: &directory)
        if directory.boolValue {
            draftState = "dossier"
        } else if exists {
            let data = try Data(contentsOf: file)
            do {
                let values = try NoteDraftStore.decode(data)
                draftState = String(describing: values.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" })
            } catch { draftState = "JSON invalide : \(Array(data))" }
        } else { draftState = "[]" }
        return [
            "pdf \(PDFDocument(url: model.storage.url(for: doc.id))?.pageCount ?? -1)",
            "base \(try model.database.document(id: doc.id)?.pageCount ?? -1)",
            "surlignages \(try model.database.highlights(documentId: doc.id).map(\.pageIndex))",
            "notes \(try model.database.comments(documentId: doc.id).map { "\($0.pageIndex):\($0.body)" })",
            "encre \(try [0, 1, 2, 3].filter { try model.database.inkDrawing(documentId: doc.id, pageIndex: $0) != nil })",
            "repères \(try model.database.bookmarks(documentId: doc.id).map(\.pageIndex))",
            "rotations \(try model.database.pageTransforms(documentId: doc.id).filter { $0.value.rotation != 0 }.keys.sorted())",
            "ocr \(try [0, 1, 2, 3].filter { try model.database.ocrResult(documentId: doc.id, pageIndex: $0, engine: "test") != nil })",
            "fichiers \(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted())",
            "rapport \((report?.pages ?? [:]).map { "\($0.key)=\($0.value.source)" }.sorted())",
            "brouillons \(draftState)",
            "carte \(String(describing: try model.review.store.card(id: card.id!)?.sourcePage))",
            "fsrs \(try model.review.store.card(id: card.id!)?.reps ?? -1)/\(try model.review.store.history(cardId: card.id!).count)",
            "autre \(try model.database.bookmarks(documentId: "other").map(\.pageIndex))",
        ]
    }

    func archiveId(_ model: AppModel, _ doc: LibraryDocument) throws -> String {
        try XCTUnwrap(model.database.pageEdits(documentId: doc.id).last { $0.kind == .removal }?.id)
    }

    func testRemoveThenRestoreGivesEverythingBack() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let before = try pageState(model, doc, card)
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertEqual(try pageState(model, doc, card), [
                "pdf 1", "base 1", "surlignages []", "notes [\"0:Note\"]", "encre [0]", "repères []", "rotations [0]",
                "ocr []", "fichiers [\"ovisocr2-0.md\"]", "rapport [\"0=0\"]", "brouillons [\"0:brouillon 1\"]",
                "carte nil", "fsrs 9/1", "autre [0]"])
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.restorePages(model, document: removed, archiveId: try archiveId(model, doc))
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertEqual(try String(contentsOf: DocumentAnalysisService.folder.appendingPathComponent(doc.id + "/fr-0.md")), "traduction 0")
        }
    }

    /// AV-DIAG-002 (R-1) : panne de lecture du fichier de brouillons (droits, dossier parent inaccessible, E/S).
    private func failDraftsRead(_ code: Int) -> (String) throws -> Void {
        { site in if site == "brouillons.lecture" { throw NSError(domain: NSCocoaErrorDomain, code: code) } }
    }

    /// Dossiers d'opération présents (`PageShift/<UUID>`) : un refus ne doit en créer aucun.
    func operationFolders(_ root: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PageShift").path)) ?? [])
    }

    /// R-1, suppression : fichier présent mais illisible → refus avant tout espace de travail, rien ne change.
    func testR1UnreadableDraftsStopRemovalBeforeAnyWrite() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            let before = try pageState(model, doc, card), bytes = try Data(contentsOf: file), folders = operationFolders(root)
            PageShift.fault = failDraftsRead(NSFileReadNoPermissionError)
            defer { PageShift.fault = nil }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(operationFolders(root), folders, "aucun dossier d'opération créé")
            XCTAssertFalse(journalExists(root))
        }
    }

    /// R-1, restauration : brouillons vivants jamais écrasés (avant : réécrits avec les seuls brouillons archivés).
    func testR1UnreadableDraftsStopRestorationAndLiveDraftsSurvive() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [0])
            try NoteDraftStore.shared.setDraft("brouillon vivant", documentId: doc.id, page: 0)
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            let before = try pageState(model, doc, card), bytes = try Data(contentsOf: file), folders = operationFolders(root)
            let archive = try self.archiveId(model, doc)
            PageShift.fault = failDraftsRead(NSFileReadNoPermissionError)
            defer { PageShift.fault = nil }
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) })
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertEqual(try Data(contentsOf: file), bytes, "brouillons vivants intacts")
            XCTAssertEqual(operationFolders(root), folders, "aucun dossier d'opération créé")
            XCTAssertFalse(journalExists(root))
        }
    }

    /// R-1, ajout : continue sans réécrire le fichier illisible.
    func testR1UnreadableDraftsDoNotBlockAdditionAndAreNotRewritten() async throws {
        try await withFixture { model, doc, root in
            try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            let bytes = try Data(contentsOf: file)
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 4)
            PageShift.fault = failDraftsRead(NSFileReadNoPermissionError)
            defer { PageShift.fault = nil }
            _ = try await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4)
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 4)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    /// R-1 : seul « fichier introuvable » vaut absence ; la suppression se fait alors normalement.
    func testR1OnlyNoSuchFileMeansNoDrafts() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            PageShift.fault = failDraftsRead(NSFileReadNoSuchFileError)
            defer { PageShift.fault = nil }
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertEqual(try pageState(model, doc, card)[0], "pdf 1")
        }
    }

    /// R-1, vraie panne sans injection : un dossier à la place du fichier rend la lecture impossible (erreur autre
    /// que « introuvable »). Exercé tel quel sur la base `f007026`, où `try? Data` avalait l'erreur.
    func testR1RealReadFailureStopsRemovalWithoutInjection() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            let before = try pageState(model, doc, card), folders = operationFolders(root)
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertEqual(operationFolders(root), folders, "aucun dossier d'opération créé")
            XCTAssertFalse(journalExists(root))
        }
    }

    /// R-1, vraie absence sans injection : fichier de brouillons retiré du disque, la suppression se fait normalement.
    func testR1TrulyMissingDraftsFileAllowsRemoval() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            try FileManager.default.removeItem(at: file)
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertEqual(try pageState(model, doc, card)[0], "pdf 1")
            XCTAssertFalse(journalExists(root))
        }
    }

    func testRemovalAndRestorationSurviveAPowerCutAtEveryStep() async throws {
        for point in Self.boundaries {
            try await withFixture { model, doc, root in
                let card = try seed(model, doc)
                let before = try pageState(model, doc, card)
                PageShift.checkpoint = { if $0 == point { throw PowerLoss.simulated } }
                await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) }, point)
                PageShift.checkpoint = nil
                let restarted = try AppModel(root: root)
                for _ in 0..<2 { PageShift.reconcile(restarted) }
                XCTAssertNil(restarted.storageRecoveryError, point)
                XCTAssertEqual(try pageState(restarted, doc, card)[0...3], ["pdf 1", "base 1", "surlignages []", "notes [\"0:Note\"]"], point)
                XCTAssertEqual(try pageState(restarted, doc, card)[11], "carte nil", point)

                let removed = try XCTUnwrap(restarted.database.document(id: doc.id))
                let archive = try archiveId(restarted, doc)
                PageShift.checkpoint = { if $0 == point { throw PowerLoss.simulated } }
                await assertThrowsAsync({ try await PageShift.restorePages(restarted, document: removed, archiveId: archive) }, point)
                PageShift.checkpoint = nil
                let again = try AppModel(root: root)
                for _ in 0..<2 { PageShift.reconcile(again) }
                XCTAssertNil(again.storageRecoveryError, point)
                XCTAssertEqual(try pageState(again, doc, card), before, point)
            }
        }
    }

    func testOpenDocumentAndConcurrentEditsAreRefused() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            model.openDocumentId = doc.id
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            model.openDocumentId = nil
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0, 1]) }, "toutes les pages")
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2)
            XCTAssertFalse(PageShift.isBusy(doc.id))
        }
    }

    func testPurgeAfterThirtyDaysMakesRestorationImpossible() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [1])
            let archive = try archiveId(model, doc)
            XCTAssertGreaterThan(PageShift.copiesSize(documentId: doc.id), 0)
            PageShift.purgeExpired(model, now: Date().addingTimeInterval(29 * 24 * 3600))
            XCTAssertNoThrow(try model.database.restorationPlan(documentId: doc.id, archiveId: archive), "pas encore échue")
            // Panne entre la base et le dossier : la purge suivante termine.
            PageShift.checkpoint = { if $0 == "purge.database" { throw PowerLoss.simulated } }
            PageShift.purgeExpired(model, now: Date().addingTimeInterval(31 * 24 * 3600))
            PageShift.checkpoint = nil
            XCTAssertGreaterThan(PageShift.copiesSize(documentId: doc.id), 0)
            PageShift.purgeExpired(model, now: Date().addingTimeInterval(31 * 24 * 3600))
            XCTAssertEqual(PageShift.copiesSize(documentId: doc.id), 0)
            XCTAssertNotNil(try model.database.pageEdit(id: archive)?.purgedAt)
            XCTAssertTrue(try model.database.archivedRows(editId: archive).isEmpty)
            let current = try XCTUnwrap(model.database.document(id: doc.id))
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: current, archiveId: archive) })
            XCTAssertEqual(try pageState(model, doc, card)[1], "base 1")
        }
    }

    /// Revue Codex de e777c68 : aucune modification des pages pendant une sauvegarde complète.
    func testPageEditsAreRefusedDuringABackup() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            LibraryBackupService.inProgress = true
            defer { LibraryBackupService.inProgress = false }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [1]) })
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 2)
        }
    }

    func testDeletingTheDocumentRemovesItsCopies() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [1])
            XCTAssertGreaterThan(PageShift.copiesSize(documentId: doc.id), 0)
            PageShift.removeCopies(documentId: doc.id)
            XCTAssertEqual(PageShift.copiesSize(documentId: doc.id), 0)
        }
    }
    /// Recette 68 : supprimer et restaurer en boucle la même page ne doit plus faire grossir la place des copies.
    func testRestorationDiscardsCopiesThatNoLongerServe() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let before = try pageState(model, doc, card)
            for _ in 0..<3 {
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.removePages(model, document: current, pages: [1])
                XCTAssertGreaterThan(PageShift.copiesSize(documentId: doc.id), 0)
                let archive = try archiveId(model, doc)
                let removed = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: removed, archiveId: archive)
                XCTAssertNil(model.storageRecoveryError)
                XCTAssertEqual(PageShift.copiesSize(documentId: doc.id), 0)
                XCTAssertNotNil(try model.database.pageEdit(id: archive)?.restoredBy)
                XCTAssertTrue(try model.database.archivedRows(editId: archive).isEmpty)
            }
            XCTAssertEqual(try pageState(model, doc, card), before)
        }
    }

    /// Recette 68 : effacement à la demande ; refusé tant qu'un journal attend sa reprise.
    func testCopiesCanBeDiscardedOnDemand() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [0])
            let archive = try archiveId(model, doc)
            let marker = root.appendingPathComponent("page-shift.json")
            try Data("{}".utf8).write(to: marker)
            XCTAssertThrowsError(try PageShift.discardCopy(model, editId: archive, documentId: doc.id))
            XCTAssertThrowsError(try PageShift.discardCopies(model, documentId: doc.id))
            try FileManager.default.removeItem(at: marker)
            XCTAssertGreaterThan(PageShift.copiesSize(documentId: doc.id), 0)
            XCTAssertThrowsError(try PageShift.discardCopy(model, editId: archive, documentId: "other"))
            try PageShift.discardCopy(model, editId: archive, documentId: doc.id)
            XCTAssertEqual(PageShift.copiesSize(documentId: doc.id), 0)
            XCTAssertNotNil(try model.database.pageEdit(id: archive)?.purgedAt)
            XCTAssertThrowsError(try model.database.restorationPlan(documentId: doc.id, archiveId: archive))
            XCTAssertEqual(try pageState(model, doc, card)[11], "carte nil", "la carte reste, sans page")
            try PageShift.discardCopies(model, documentId: doc.id) // rien à effacer : sans erreur
        }
    }

    func testF2TamperedRestorationCardsAfterDatabaseCommitAreRefused() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [0])
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            PageShift.checkpoint = { if $0 == "database.after" { throw PowerLoss.simulated } }
            await assertThrowsAsync { try await PageShift.restorePages(model, document: removed, archiveId: try archiveId(model, doc)) }
            PageShift.checkpoint = nil
            let marker = root.appendingPathComponent("page-shift.json")
            let authentic = try Data(contentsOf: marker)
            var pending = try JSONDecoder().decode(PageShift.Pending.self, from: authentic)
            pending.restoration?.cards = [card.id!: 999]
            try JSONEncoder().encode(pending).write(to: marker)
            PageShift.reconcile(model)
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertNil(try model.review.store.card(id: card.id!)?.sourcePage)
            XCTAssertEqual(PDFDocument(url: model.storage.url(for: doc.id))?.pageCount, 1)
            try authentic.write(to: marker)
            PageShift.reconcile(model)
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertEqual(try model.review.store.card(id: card.id!)?.sourcePage, 0)
        }
    }

    func testF3IncompleteOrAlteredArchivesAreRefusedBeforeMutation() async throws {
        for item in ["original.pdf", "original-report.json", "original-drafts.json", "original-files", "original-files/fr-0.md", "manifest.json"] {
            for corrupt in [false, true] {
                try await withFixture { model, doc, root in
                    let card = try seed(model, doc)
                    try await PageShift.removePages(model, document: doc, pages: [0])
                    let archive = try archiveId(model, doc)
                    let folder = root.appendingPathComponent("PageShift/" + archive)
                    let url = folder.appendingPathComponent(item)
                    let held = root.appendingPathComponent("held")
                    try FileManager.default.moveItem(at: url, to: held)
                    if corrupt { try Data("altéré".utf8).write(to: url) }
                    let before = try pageState(model, doc, card)
                    let removed = try XCTUnwrap(model.database.document(id: doc.id))
                    await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) }, "\(item), altéré=\(corrupt)")
                    XCTAssertEqual(try pageState(model, doc, card), before)
                    XCTAssertNil(try model.database.pageEdit(id: archive)?.restoredBy)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("page-shift.json").path))
                }
            }
        }
    }

    /// R-8 à R-10 (recette 1.7.0) : les pages en boucle gardées suivent la suppression ; une page restaurée est seule
    /// à réexaminer, et retrouve ce que l'utilisateur y avait signalé à tort.
    func testLoopCheckFollowsRemovedAndRestoredPages() async throws {
        try await withFixture { model, doc, _ in
            _ = try seed(model, doc)
            let url = DocumentAnalysisService.folder.appendingPathComponent(doc.id + ".json")
            func report() throws -> DocumentAnalysis { try JSONDecoder().decode(DocumentAnalysis.self, from: Data(contentsOf: url)) }
            var before = try report()
            before.loopCheck = LoopCheck(date: Date(), scan: RepetitionDetector.scan(
                pages: [0, 1], readers: ["ovisocr2"], ocrReader: "ovisocr2",
                read: { page, _ in String(repeating: "の", count: 100 + page) }, corrected: { _ in false }))
            before.rejectLoops(page: 0)
            before.rejectLoops(page: 1)
            before.imageText = [0: ["図"], 1: ["表"]]
            try JSONEncoder().encode(before).write(to: url)
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(try report().loops, [])
            XCTAssertEqual(try report().rejectedLoops.map(\.page), [0], "l'ancienne page 1, toujours signalée à tort")
            XCTAssertEqual(try report().imageText, [0: ["表"]], "le texte des illustrations suit sa page")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.restorePages(model, document: removed, archiveId: try archiveId(model, doc))
            XCTAssertEqual(try report().loopCheck?.pending, [0])
            XCTAssertEqual(try report().loopCheck?.date, before.loopCheck?.date, "pas de nouvelle recherche complète")
            XCTAssertEqual(try report().rejectedLoops.map(\.page), [0, 1], "la page revenue garde sa boucle et son rejet")
            XCTAssertEqual(Set(try report().loopRejected?.map(\.page) ?? []), [0, 1])
            XCTAssertEqual(try report().imageText, before.imageText)
        }
    }

    func testF3ArchivedReportRestoredWhenLiveReportIsAbsent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [0])
            let reportURL = DocumentAnalysisService.folder.appendingPathComponent(doc.id + ".json")
            try FileManager.default.moveItem(at: reportURL, to: root.appendingPathComponent("held-report"))
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            try await PageShift.restorePages(model, document: removed, archiveId: try archiveId(model, doc))
            let report = try JSONDecoder().decode(DocumentAnalysis.self, from: Data(contentsOf: reportURL))
            XCTAssertEqual(Set(report.pages.keys), [0], "seule la page restaurée, pas l'analyse active effacée depuis")
        }
    }


}

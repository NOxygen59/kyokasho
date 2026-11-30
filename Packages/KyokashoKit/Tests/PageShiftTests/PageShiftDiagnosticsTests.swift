// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import OCRKit
import ReaderCore
import XCTest

/// Crochet d'un point d'injection : compte tous les passages et applique `action` au site visé (panne lancée, ou
/// situation réelle rendue à cet instant : fichier retiré, droits retirés). Sans action, il ne lance rien.
@MainActor final class SiteHook {
    private(set) var hits: [String] = []
    func count(_ site: String) -> Int { hits.filter { $0 == site }.count }
    static func install(_ site: String, _ action: @escaping () throws -> Void = {}) -> SiteHook {
        let hook = SiteHook()
        PageShift.fault = { name in
            hook.hits.append(name)
            if name == site { try action() }
        }
        return hook
    }
}

/// PLAN-DIAG-001 E3 tranche 1 (inventaire `E3-T1-INVENTAIRE-PAGESHIFT-v3.md`, AV-DIAG-003) : chaque repli de
/// PageShift garde exactement son effet, émet un événement typé sur une vraie erreur, et se tait sur une absence normale.
extension PageShiftRecoveryTests {
    func cocoa(_ code: Int) -> NSError { NSError(domain: NSCocoaErrorDomain, code: code) }
    var steps: [String] { DiagnosticRecorder.shared.events.map { $0.step.description } }
    /// `seed` enregistre un résultat OCR non décodable : tout remplacement émet donc le site 7, légitimement.
    var stepsBesidesSeedOCR: [String] { steps.filter { $0 != "corrections_resultat_illisible" } }
    var markerURL: URL { PageShift.support.appendingPathComponent("page-shift.json") }

    func assertFallback(_ step: String, cause: DiagnosticCause, documentId: String?, besidesSeedOCR: Bool = false,
                        file: StaticString = #filePath, line: UInt = #line) {
        let events = DiagnosticRecorder.shared.events.filter {
            !besidesSeedOCR || $0.step.description != "corrections_resultat_illisible"
        }
        XCTAssertEqual(events.count, 1, "\(events.map { $0.step.description })", file: file, line: line)
        guard let event = events.first else { return }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, .pages, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertEqual(event.ref, documentId.map { DiagnosticCenter.shared.ref($0) }, file: file, line: line)
    }

    // MARK: - Essais Foundation isolés et fonctions pures (§ 9 C4, § 10 C4' (a), § 11)

    func testIsMissingFileLooksOnlyAtTheTopLevelError() {
        XCTAssertTrue(PageShift.isMissingFile(cocoa(NSFileNoSuchFileError)))
        XCTAssertTrue(PageShift.isMissingFile(cocoa(NSFileReadNoSuchFileError)))
        XCTAssertTrue(PageShift.isMissingFile(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))])
        XCTAssertFalse(PageShift.isMissingFile(wrapped), "une permission de premier niveau reste une panne")
        XCTAssertFalse(PageShift.isMissingFile(cocoa(NSFileReadUnknownError)))
        XCTAssertFalse(PageShift.isMissingFile(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))))
    }

    /// Codes réellement renvoyés par chaque API utilisée par PageShift, sur de vrais fichiers.
    func testFoundationCodesAreClassifiedAsMeasured() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("codes-" + UUID().uuidString)
        let locked = root.appendingPathComponent("verrou")
        let inside = locked.appendingPathComponent("f")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside)
        chmod(locked.path, 0)
        defer { chmod(locked.path, 0o755); try? FileManager.default.removeItem(at: root) }
        let missing = root.appendingPathComponent("absent")
        func classify(_ body: () throws -> Any?) -> Bool? {
            do { _ = try body(); return nil } catch { return PageShift.isMissingFile(error) }
        }
        let fm = FileManager.default
        XCTAssertEqual(classify { try Data(contentsOf: missing) }, true)
        XCTAssertEqual(classify { try Data(contentsOf: inside) }, false)
        XCTAssertEqual(classify { try DocumentImporter.sha256(of: missing) }, true)
        XCTAssertEqual(classify { try DocumentImporter.sha256(of: inside) }, false)
        XCTAssertEqual(classify { try fm.contentsOfDirectory(at: missing, includingPropertiesForKeys: nil) }, true)
        XCTAssertEqual(classify { try fm.contentsOfDirectory(at: locked, includingPropertiesForKeys: nil) }, false)
        XCTAssertEqual(classify { try URL(fileURLWithPath: missing.path).resourceValues(forKeys: [.creationDateKey]).creationDate }, true)
        XCTAssertEqual(classify { try URL(fileURLWithPath: inside.path).resourceValues(forKeys: [.creationDateKey]).creationDate }, false)
        XCTAssertEqual(classify { try fm.attributesOfItem(atPath: missing.path) }, true)
        XCTAssertEqual(classify { try fm.attributesOfItem(atPath: inside.path) }, false)
        XCTAssertEqual(classify { try fm.removeItem(at: missing) }, true)
        XCTAssertEqual(classify { try fm.removeItem(at: inside) }, false)
    }

    func testCopyDeadlineReadsTheFallbackDateOnlyWithoutManifest() {
        let manifest = PageShift.Manifest(editId: UUID().uuidString, documentId: "d", kind: "removal",
                                          createdAt: Date(timeIntervalSince1970: 100))
        var asked = 0
        XCTAssertEqual(PageShift.copyDeadline(manifest: manifest, readDate: { asked += 1; return Date() }),
                       Date(timeIntervalSince1970: 100))
        XCTAssertEqual(asked, 0, "fiche valide : la date de secours n'est pas demandée")
        XCTAssertEqual(PageShift.copyDeadline(manifest: nil, readDate: { Date(timeIntervalSince1970: 7) }),
                       Date(timeIntervalSince1970: 7))
        XCTAssertEqual(PageShift.copyDeadline(manifest: nil, readDate: { nil }), .distantPast)
    }

    func testStoredSizeNeverTurnsAnUnknownSizeIntoZero() {
        XCTAssertEqual(PageShift.storedSize([.size: NSNumber(value: 42)]), 42)
        XCTAssertNil(PageShift.storedSize([.size: "42"]))
        XCTAssertNil(PageShift.storedSize([:]))
    }

    // MARK: - Sites 2 et 3 : échec d'un remplacement direct

    func testSites2And3NominalFailureRemovesTheJournalSilently() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            await assertThrowsAsync({ try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                throw self.cocoa(NSFileWriteUnknownError)
            } })
            XCTAssertFalse(journalExists(root))
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite2DatabaseReadFailureKeepsTheJournalAndBlocksWithTheInitialError() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let hook = SiteHook.install("remplacement.lecture_base") { throw self.cocoa(NSFileReadUnknownError) }
            var thrown: NSError?
            do { _ = try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                throw self.cocoa(NSFileWriteUnknownError)
            } } catch { thrown = error as NSError }
            XCTAssertEqual(thrown?.code, NSFileWriteUnknownError, "erreur initiale relancée")
            XCTAssertEqual(hook.count("remplacement.lecture_base"), 1)
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 0)
            XCTAssertTrue(journalExists(root), "journal gardé")
            XCTAssertNotNil(model.storageRecoveryError, "block reçoit l'erreur initiale")
            XCTAssertTrue(DiagnosticRecorder.shared.errors.contains { $0.contains("\(NSFileWriteUnknownError)") })
            assertFallback("remplacement_lecture_base", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError),
                           documentId: doc.id)
        }
    }

    func testSite2OriginalGoneBlocksWithoutFallbackEvent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let hook = SiteHook.install("remplacement.lecture_base")
            await assertThrowsAsync({ try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try model.database.deleteDocument(id: doc.id)
                throw self.cocoa(NSFileWriteUnknownError)
            } })
            XCTAssertEqual(hook.count("remplacement.lecture_base"), 1)
            XCTAssertTrue(journalExists(root))
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertTrue(steps.isEmpty, "absence en base : aucun repli")
        }
    }

    func testSite3JournalRemovalFailureKeepsItWithoutBlocking() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let hook = SiteHook.install("remplacement.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
            var thrown: NSError?
            do { _ = try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                throw self.cocoa(NSFileWriteUnknownError)
            } } catch { thrown = error as NSError }
            XCTAssertEqual(thrown?.code, NSFileWriteUnknownError)
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertTrue(journalExists(root))
            XCTAssertNil(model.storageRecoveryError, "pas de nouveau block")
            assertFallback("remplacement_journal_non_retire",
                           cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError), documentId: doc.id)
        }
    }

    func testSite3JournalAlreadyGoneIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let marker = markerURL
            let hook = SiteHook.install("remplacement.retrait_journal") { try FileManager.default.removeItem(at: marker) }
            await assertThrowsAsync({ try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                throw self.cocoa(NSFileWriteUnknownError)
            } })
            XCTAssertEqual(hook.count("remplacement.retrait_journal"), 1)
            XCTAssertFalse(journalExists(root))
            XCTAssertTrue(steps.isEmpty)
        }
    }

    // MARK: - Site 4 : PDF temporaire

    func pageEditFolders() -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix("PageEdit-") })
    }

    func testSite4CleanupFailureAfterSuccessLeavesTheFolderAndChangesNothingElse() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let before = pageEditFolders()
            let hook = SiteHook.install("pdf_temporaire.retrait") { throw self.cocoa(NSFileWriteNoPermissionError) }
            try await PageShift.removePages(model, document: doc, pages: [0])
            PageShift.fault = nil
            XCTAssertEqual(hook.count("pdf_temporaire.retrait"), 1)
            let residual = pageEditFolders().subtracting(before)
            XCTAssertEqual(residual.count, 1, "dossier résiduel")
            for name in residual { try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(name)) }
            XCTAssertEqual(try pageState(model, doc, card)[0], "pdf 1", "même résultat que sans panne de nettoyage")
            XCTAssertFalse(journalExists(root))
            assertFallback("pdf_temporaire_non_efface", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError),
                           documentId: doc.id)
        }
    }

    func testSite4CleanupFailureAfterAnErrorKeepsTheSameError() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let before = try pageState(model, doc, card)
            PageShift.checkpoint = { if $0 == "build.after" { throw self.cocoa(NSFileWriteUnknownError) } }
            let hook = SiteHook.install("pdf_temporaire.retrait") { throw self.cocoa(NSFileWriteNoPermissionError) }
            var thrown: NSError?
            do { try await PageShift.removePages(model, document: doc, pages: [0]) } catch { thrown = error as NSError }
            PageShift.checkpoint = nil
            PageShift.fault = nil
            XCTAssertEqual(thrown?.code, NSFileWriteUnknownError, "même erreur qu'avec un nettoyage nominal")
            XCTAssertEqual(hook.count("pdf_temporaire.retrait"), 1)
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertFalse(journalExists(root))
            assertFallback("pdf_temporaire_non_efface", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError),
                           documentId: doc.id)
        }
    }

    func testSite4AdditionNeverReachesTheCleanup() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 4)
            let hook = SiteHook.install("pdf_temporaire.retrait") { throw self.cocoa(NSFileWriteNoPermissionError) }
            _ = try await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4)
            XCTAssertEqual(hook.count("pdf_temporaire.retrait"), 0)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    // MARK: - Sites 5 et 6 : brouillons de notes

    func testSite5RealReadFailureEmitsAndRefuses() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(steps, ["brouillons_lecture"])
            XCTAssertEqual(DiagnosticRecorder.shared.events.first?.ref, DiagnosticCenter.shared.ref(doc.id))
        }
    }

    func testSite5TrulyMissingDraftsAreSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try FileManager.default.removeItem(at: NoteDraftStore.shared.url(documentId: doc.id))
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite6CorruptDraftsRefuseRemovalAndEmit() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            try Data("illisible".utf8).write(to: file)
            let before = try pageState(model, doc, card), folders = operationFolders(root)
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertEqual(try Data(contentsOf: file), Data("illisible".utf8))
            XCTAssertEqual(operationFolders(root), folders)
            XCTAssertFalse(journalExists(root))
            XCTAssertEqual(steps, ["brouillons_illisibles"])
        }
    }

    func testSite6CorruptDraftsDoNotBlockAdditionAndEmit() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            try Data("illisible".utf8).write(to: file)
            let merged = root.appendingPathComponent("input.pdf")
            try writePDF(merged, pages: 4)
            _ = try await PageShift.apply(model, document: doc, merged: merged, offset: 2, newCount: 4)
            XCTAssertEqual(try model.database.document(id: doc.id)?.pageCount, 4)
            XCTAssertEqual(try Data(contentsOf: file), Data("illisible".utf8))
            XCTAssertEqual(steps, ["brouillons_illisibles"])
        }
    }

    // MARK: - Site 7 : corrections OCR mises de côté (hors acteur, plafonné)

    func testSite7InvalidResultsEmitOnceAndValidCorrectionsAreKept() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            try model.database.save(OCRResultRecord(documentId: doc.id, pageIndex: 0, engine: "vision",
                                                    json: try JSONEncoder().encode(ocrPage(lines: ["相対湿度"], corrected: [0: "相対湿度計"])),
                                                    durationMs: 1))
            try model.database.save(OCRResultRecord(documentId: doc.id, pageIndex: 1, engine: "vision",
                                                    json: Data("non décodable".utf8), durationMs: 1))
            try model.database.save(OCRResultRecord(documentId: doc.id, pageIndex: 1, engine: "autre",
                                                    json: Data("non décodable non plus".utf8), durationMs: 1))
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            let pending = CorrectionAsideStore.shared.pendingCorrections(documentId: plan.newDocumentId, pageIndex: 0, engine: "vision")
            XCTAssertEqual(pending.map { $0.entry }, [KeptCorrection(original: "相対湿度", corrected: "相対湿度計")])
            let events = DiagnosticRecorder.shared.events.filter { $0.step.description == "corrections_resultat_illisible" }
            XCTAssertEqual(events.count, 1, "deux résultats invalides, même cause : une émission")
            XCTAssertEqual(events.first?.ref, DiagnosticCenter.shared.ref(doc.id), "référence du document source")
        }
    }

    /// Plafond par lancement (AV3-04), injection hors acteur (AV3-03).
    func testSite7CapIsPerLaunchAndPerCause() throws {
        let valid = try JSONEncoder().encode(ocrPage(lines: ["手順"]))
        let calls = LockedCounter()
        PageShift.offActorFault.set { site in
            calls.add()
            if site == "corrections.decodage" { throw NSError(domain: NSCocoaErrorDomain, code: 256) }
        }
        defer { PageShift.offActorFault.set(nil); DiagnosticRecorder.shared.reset(); DiagnosticOnceFilter.shared.reset() }
        DiagnosticRecorder.shared.reset(); DiagnosticOnceFilter.shared.reset()
        try PageShift.asideCorrections("source", "nouveau", 0, "vision", valid)
        try PageShift.asideCorrections("source", "nouveau", 1, "vision", valid)
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(steps, ["corrections_resultat_illisible"], "même cause répétée : une émission")
        PageShift.offActorFault.set { _ in throw NSError(domain: NSCocoaErrorDomain, code: 257) }
        try PageShift.asideCorrections("autre-source", "nouveau", 0, "vision", valid)
        XCTAssertEqual(DiagnosticRecorder.shared.events.map { $0.cause.text },
                       ["\(NSCocoaErrorDomain)#256", "\(NSCocoaErrorDomain)#257"], "cause distincte : émission")
        DiagnosticOnceFilter.shared.reset()
        try PageShift.asideCorrections("source", "nouveau", 0, "vision", valid)
        XCTAssertEqual(DiagnosticRecorder.shared.events.count, 3, "lancement neuf : réémission")
    }

    /// `keep` reste hors du `catch` : une écriture des corrections impossible arrête toujours la bascule.
    func testSite7KeepFailureStillStopsTheRekeyWithoutDecodeEvent() async throws {
        try await withFixture { model, doc, root in
            // Sans `seed` : son résultat OCR non décodable émettrait le site 7 et masquerait le témoin.
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            try model.database.save(OCRResultRecord(documentId: doc.id, pageIndex: 0, engine: "vision",
                                                    json: try JSONEncoder().encode(ocrPage(lines: ["相対湿度"], corrected: [0: "相対湿度計"])),
                                                    durationMs: 1))
            try Data("bloque".utf8).write(to: root.appendingPathComponent("Corrections-remplacement"))
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            await assertThrowsAsync({ try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            } })
            XCTAssertNotNil(try model.database.document(id: doc.id), "ancien document conservé")
            XCTAssertNotNil(try model.database.ocrResult(documentId: doc.id, pageIndex: 0, engine: "vision"), "cache conservé")
            XCTAssertFalse(steps.contains("corrections_resultat_illisible"))
        }
    }

    func testSite7ResumeAlsoEmits() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            try model.database.save(OCRResultRecord(documentId: doc.id, pageIndex: 1, engine: "vision",
                                                    json: Data("non décodable".utf8), durationMs: 1))
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            let restarted = try AppModel(root: root)
            PageShift.reconcile(restarted)
            XCTAssertFalse(journalExists(root))
            XCTAssertEqual(steps.filter { $0 == "corrections_resultat_illisible" }.count, 1)
        }
    }

    // MARK: - Sites 8 et 9 : reprise d'un remplacement

    func testSite8HashReadFailureSuspendsAndEmits() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            let restarted = try AppModel(root: root)
            let hook = SiteHook.install("remplacement.empreinte") { throw self.cocoa(NSFileReadNoPermissionError) }
            PageShift.reconcile(restarted)
            PageShift.fault = nil
            XCTAssertEqual(hook.count("remplacement.empreinte"), 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: plan.source.path), "ni déplacement")
            XCTAssertFalse(journalExists(root), "journal retiré, même suspension")
            XCTAssertTrue(DiagnosticRecorder.shared.errors.contains { $0.contains("Remplacement suspendu") })
            try assertUnshifted(restarted, doc, card)
            assertFallback("remplacement_empreinte_lecture",
                           cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError), documentId: doc.id)
        }
    }

    func testSite8MissingSourceIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            let source = plan.source
            let hook = SiteHook.install("remplacement.empreinte") { try FileManager.default.removeItem(at: source) }
            PageShift.reconcile(try AppModel(root: root))
            XCTAssertEqual(hook.count("remplacement.empreinte"), 1)
            XCTAssertFalse(journalExists(root))
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite9JournalRemovalFailureKeepsTheSuspendedJournal() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            try FileManager.default.removeItem(at: plan.source)
            let restarted = try AppModel(root: root)
            let hook = SiteHook.install("reprise.retrait_journal") { throw self.cocoa(NSFileWriteNoPermissionError) }
            PageShift.reconcile(restarted)
            PageShift.fault = nil
            XCTAssertEqual(hook.count("reprise.retrait_journal"), 1)
            XCTAssertTrue(journalExists(root), "journal gardé")
            XCTAssertTrue(DiagnosticRecorder.shared.errors.contains { $0.contains("Remplacement suspendu") }, "diagnostic existant")
            try assertUnshifted(restarted, doc, card)
            assertFallback("reprise_journal_non_retire",
                           cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError), documentId: doc.id)
        }
    }

    func testSite9JournalAlreadyGoneIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            try FileManager.default.removeItem(at: plan.source)
            let marker = markerURL
            let hook = SiteHook.install("reprise.retrait_journal") { try FileManager.default.removeItem(at: marker) }
            PageShift.reconcile(try AppModel(root: root))
            XCTAssertEqual(hook.count("reprise.retrait_journal"), 1)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    // MARK: - Site 10 : relance de la lecture IA

    func testSite10DatabaseReadFailureSkipsOnlyPageShiftsRelaunch() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            DocumentScan.started = []
            let hook = SiteHook.install("relance_ia.lecture_base") { throw self.cocoa(NSFileReadUnknownError) }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(hook.count("relance_ia.lecture_base"), 1)
            XCTAssertTrue(DocumentScan.started.isEmpty, "aucune relance de PageShift")
            XCTAssertFalse(journalExists(root), "aucune erreur propagée : la bascule finit")
            assertFallback("relance_ia_lecture_base", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError),
                           documentId: plan.newDocumentId, besidesSeedOCR: true)
        }
    }

    func testSite10NominalRelaunchIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            DocumentScan.started = []
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(DocumentScan.started.count, 1)
            XCTAssertTrue(stepsBesidesSeedOCR.isEmpty)
        }
    }

    // MARK: - Sites 11 et 12 : rapport d'analyse

    func testSite11UnreadableReportIsMovedAsIs() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            let folder = DocumentAnalysisService.folder
            let bytes = Data("rapport illisible".utf8)
            try bytes.write(to: folder.appendingPathComponent(doc.id + ".json"))
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(plan.newDocumentId + ".json")), bytes, "jamais réencodé")
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(doc.id + ".json").path))
            XCTAssertTrue(stepsBesidesSeedOCR.isEmpty)
        }
    }

    func testSite12SourceRemovalFailureKeepsTheSource() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            let folder = DocumentAnalysisService.folder
            let hook = SiteHook.install("rapport.retrait_source") { throw self.cocoa(NSFileWriteNoPermissionError) }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(hook.count("rapport.retrait_source"), 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(doc.id + ".json").path), "source gardée")
            let target = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(plan.newDocumentId + ".json"))) as? [String: Any]
            XCTAssertEqual(target?["documentId"] as? String, plan.newDocumentId, "cible réécrite")
            let events = DiagnosticRecorder.shared.events.filter { $0.step.description == "rapport_source_non_effacee" }
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events.first?.ref, DiagnosticCenter.shared.ref(plan.newDocumentId))
        }
    }

    func testSite12SourceAlreadyGoneIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            let source = DocumentAnalysisService.folder.appendingPathComponent(doc.id + ".json")
            let hook = SiteHook.install("rapport.retrait_source") { try FileManager.default.removeItem(at: source) }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(hook.count("rapport.retrait_source"), 1)
            XCTAssertFalse(steps.contains("rapport_source_non_effacee"))
        }
    }

    // MARK: - Sites 14, 15 et 17 : copies d'opération

    /// Copie réelle d'une suppression (fiche valide), puis `extra` copies de la même fiche sous d'autres UUID.
    func makeCopies(_ model: AppModel, _ doc: LibraryDocument, extra: Int = 0) async throws -> [URL] {
        try await PageShift.removePages(model, document: doc, pages: [0])
        let first = try XCTUnwrap(PageShift.copies().first?.folder)
        var folders = [first]
        for _ in 0..<extra {
            let other = first.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            var manifest = try JSONDecoder().decode(PageShift.Manifest.self, from: Data(contentsOf: first.appendingPathComponent("manifest.json")))
            manifest.editId = other.lastPathComponent
            try JSONEncoder().encode(manifest).write(to: other.appendingPathComponent("manifest.json"))
            folders.append(other)
        }
        DiagnosticRecorder.shared.reset()
        DiagnosticOnceFilter.shared.reset()
        return folders
    }

    func testSite14ListFailureIsCappedAndRepairReadsNormally() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            XCTAssertTrue(PageShift.copies().isEmpty)
            XCTAssertTrue(steps.isEmpty, "racine absente : silence (filtre vierge)")
            _ = try await makeCopies(model, doc)
            var code = NSFileReadNoPermissionError
            let hook = SiteHook.install("copies.liste") { throw self.cocoa(code) }
            XCTAssertTrue(PageShift.copies().isEmpty)
            XCTAssertEqual(PageShift.copiesSize(), 0)
            PageShift.purgeExpired(model, now: Date().addingTimeInterval(365 * 86_400))
            XCTAssertEqual(hook.count("copies.liste"), 3)
            XCTAssertEqual(steps, ["copies_liste"], "trois appelants, même cause : une émission")
            code = NSFileReadUnknownError
            XCTAssertTrue(PageShift.copies().isEmpty)
            XCTAssertEqual(steps, ["copies_liste", "copies_liste"], "cause distincte : émission")
            PageShift.fault = nil
            XCTAssertEqual(PageShift.copies().count, 1, "réparé : relu normalement, copie intacte, sans remise à zéro")
            DiagnosticOnceFilter.shared.reset()
            PageShift.fault = { if $0 == "copies.liste" { throw self.cocoa(NSFileReadUnknownError) } }
            _ = PageShift.copies()
            XCTAssertEqual(steps.count, 3, "lancement neuf : réémission")
        }
    }

    func testSite15ManifestReadFailureIsCappedAcrossCopies() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            _ = try await makeCopies(model, doc, extra: 1)
            let hook = SiteHook.install("copie.fiche_lecture") { throw self.cocoa(NSFileReadNoPermissionError) }
            let listed = PageShift.copies()
            _ = PageShift.copies()
            XCTAssertEqual(hook.count("copie.fiche_lecture"), 4)
            XCTAssertTrue(listed.allSatisfy { $0.manifest == nil })
            XCTAssertEqual(steps.filter { $0 == "copie_fiche_lecture" }.count, 1, "deux copies, deux appels : une émission")
            PageShift.fault = { if $0 == "copie.fiche_lecture" { throw self.cocoa(NSFileReadUnknownError) } }
            _ = PageShift.copies()
            XCTAssertEqual(steps.filter { $0 == "copie_fiche_lecture" }.count, 2, "cause distincte")
            PageShift.fault = nil
            XCTAssertTrue(PageShift.copies().allSatisfy { $0.manifest != nil }, "réparé : fiches relues")
        }
    }

    func testSite15CorruptManifestKeepsTheFallbackAndIsCapped() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc, extra: 1)
            try Data("pas du JSON".utf8).write(to: folders[0].appendingPathComponent("manifest.json"))
            try Data("{\"editId\":\"x\"}".utf8).write(to: folders[1].appendingPathComponent("manifest.json"))
            let listed = PageShift.copies()
            _ = PageShift.copies()
            XCTAssertTrue(listed.allSatisfy { $0.manifest == nil })
            let causes = DiagnosticRecorder.shared.events.filter { $0.step.description == "copie_fiche_illisible" }.map { $0.cause.text }
            // § 11 : deux formes invalides ; une émission par cause rendue (une ou deux selon Foundation), jamais plus.
            XCTAssertEqual(causes.count, Set(causes).count)
            XCTAssertTrue((1...2).contains(causes.count), "\(causes)")
            XCTAssertTrue(DiagnosticRecorder.shared.events.allSatisfy { $0.ref == nil })
            DiagnosticOnceFilter.shared.reset()
            DiagnosticRecorder.shared.reset()
            _ = PageShift.copies()
            XCTAssertEqual(steps.filter { $0 == "copie_fiche_illisible" }.count, causes.count, "lancement neuf : réémission")
        }
    }

    func testSite15DateReadOnlyWithoutManifestAndCapped() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc, extra: 1)
            let valid = SiteHook.install("copie.date_lecture")
            _ = PageShift.copies()
            XCTAssertEqual(valid.count("copie.date_lecture"), 0, "fiche valide : pas de lecture de secours")
            for folder in folders { try FileManager.default.removeItem(at: folder.appendingPathComponent("manifest.json")) }
            XCTAssertTrue(PageShift.copies().allSatisfy { $0.created != .distantPast })
            XCTAssertTrue(steps.isEmpty, "fiche absente, date lue : silence")
            let hook = SiteHook.install("copie.date_lecture") { throw self.cocoa(NSFileReadNoPermissionError) }
            let listed = PageShift.copies()
            XCTAssertEqual(hook.count("copie.date_lecture"), 2)
            XCTAssertTrue(listed.allSatisfy { $0.created == .distantPast }, "même échéance de secours")
            XCTAssertEqual(steps, ["copie_date_lecture"])
        }
    }

    func testSite17RemovalFailureLeavesOnlyThatCopy() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc, extra: 1)
            var first = true
            let hook = SiteHook.install("copie.retrait") {
                if first { first = false; throw self.cocoa(NSFileWriteNoPermissionError) }
            }
            PageShift.removeCopies(documentId: doc.id)
            XCTAssertEqual(hook.count("copie.retrait"), 2, "la boucle continue")
            XCTAssertEqual(folders.filter { FileManager.default.fileExists(atPath: $0.path) }.count, 1, "seule la copie en panne reste")
            assertFallback("copie_document_supprime_non_effacee",
                           cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError), documentId: doc.id)
        }
    }

    func testSite17CopyAlreadyGoneIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc)
            let hook = SiteHook.install("copie.retrait") { try FileManager.default.removeItem(at: folders[0]) }
            PageShift.removeCopies(documentId: doc.id)
            XCTAssertEqual(hook.count("copie.retrait"), 1)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    // MARK: - Sites 18 à 20 : mise de côté d'un journal refusé

    /// Journal « pages » qui n'a rien changé (ancien nombre de pages, ancienne taille du PDF).
    func writePagesJournal(_ model: AppModel, _ doc: LibraryDocument, oldSize: Int64? = nil) throws {
        let size = try oldSize ?? Int64(XCTUnwrap(PageShift.storedSize(
            FileManager.default.attributesOfItem(atPath: model.storage.url(for: doc.id).path))))
        let p = PageShift.Pending(documentId: doc.id, offset: 0, oldCount: doc.pageCount, oldSize: size,
                                  newCount: doc.pageCount + 1, newSize: size + 1, stage: "prepared", version: 1,
                                  transaction: UUID().uuidString, oldHash: nil, newHash: nil, hasReport: false)
        try JSONEncoder().encode(p).write(to: markerURL)
    }

    func testSite18ReadFailureRefusesAndKeepsTheJournal() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            let bytes = try Data(contentsOf: markerURL)
            let hook = SiteHook.install("journal.lecture") { throw self.cocoa(NSFileReadNoPermissionError) }
            PageShift.setAsideRejectedJournal(model)
            XCTAssertEqual(hook.count("journal.lecture"), 1)
            XCTAssertNotNil(model.storageRecoveryError, "refus constaté")
            XCTAssertEqual(try Data(contentsOf: markerURL), bytes)
            assertFallback("journal_lecture", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError),
                           documentId: nil)
        }
    }

    func testSite18CorruptJournalRefusesAndEmits() async throws {
        try await withFixture { model, doc, root in
            try Data("journal corrompu".utf8).write(to: markerURL)
            PageShift.setAsideRejectedJournal(model)
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertEqual(try Data(contentsOf: markerURL), Data("journal corrompu".utf8))
            XCTAssertEqual(steps, ["journal_illisible"])
            XCTAssertNil(DiagnosticRecorder.shared.events.first?.ref)
        }
    }

    func testSite18JournalVanishingAfterTheGuardRefusesSilently() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            let marker = markerURL
            let hook = SiteHook.install("journal.lecture") { try FileManager.default.removeItem(at: marker) }
            PageShift.setAsideRejectedJournal(model)
            XCTAssertEqual(hook.count("journal.lecture"), 1)
            XCTAssertNotNil(model.storageRecoveryError, "refus prudent")
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite19OriginalReadFailureRefusesAndEmits() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            let hook = SiteHook.install("journal.lecture_ancien") { throw self.cocoa(NSFileReadUnknownError) }
            PageShift.setAsideRejectedJournal(model)
            XCTAssertEqual(hook.count("journal.lecture_ancien"), 1)
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
            assertFallback("journal_lecture_base_ancien", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError),
                           documentId: doc.id)
        }
    }

    func testSite19OriginalAbsentRefusesSilently() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            try model.database.deleteDocument(id: doc.id)
            PageShift.setAsideRejectedJournal(model)
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite19SameIdsSkipTheSecondRead() async throws {
        try await withFixture { model, doc, root in
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            var p = try journal(root)
            p.newDocumentId = doc.id
            try JSONEncoder().encode(p).write(to: markerURL)
            let hook = SiteHook.install("journal.lecture_nouveau")
            XCTAssertTrue(PageShift.journalHadNoEffect(model))
            XCTAssertEqual(hook.count("journal.lecture_nouveau"), 0)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite19NewDocumentPresentRefusesSilently() async throws {
        try await withFixture { model, doc, root in
            let (plan, _) = try replacementPlan(root, pages: 3)
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            var present = doc
            present.id = plan.newDocumentId
            try model.database.save(present)
            XCTAssertFalse(PageShift.journalHadNoEffect(model))
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite20SizeReadFailureRefusesAndEmits() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            XCTAssertTrue(PageShift.journalHadNoEffect(model), "témoin : sans panne, aucun effet")
            XCTAssertTrue(steps.isEmpty, "succès : silence")
            let hook = SiteHook.install("journal.taille") { throw self.cocoa(NSFileReadNoPermissionError) }
            PageShift.setAsideRejectedJournal(model)
            XCTAssertEqual(hook.count("journal.taille"), 1)
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
            assertFallback("journal_taille_lecture", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError),
                           documentId: doc.id)
        }
    }

    func testSite20MissingPDFRefusesSilently() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            try FileManager.default.removeItem(at: model.storage.url(for: doc.id))
            PageShift.setAsideRejectedJournal(model)
            XCTAssertNotNil(model.storageRecoveryError, "PDF absent : refus")
            XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path), "journal gardé")
            XCTAssertTrue(steps.isEmpty, "aucun nouveau repli")
        }
    }
}

/// Compteur sûr hors acteur pour le crochet du site 7.
final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

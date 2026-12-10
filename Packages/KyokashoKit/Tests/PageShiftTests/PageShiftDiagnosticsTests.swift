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
    /// Erreur rendue par le même décodeur que PageShift pour ces octets de brouillons (nil s'ils décodent).
    func decodeError(_ bytes: Data) -> Error? {
        do { _ = try NoteDraftStore.decode(bytes); return nil } catch { return error }
    }

    /// Champs comparables d'un événement (le type n'est pas `Equatable`).
    func signature(_ e: DiagnosticEvent) -> String {
        "\(e.step)|\(e.level.rawValue)|\(e.zone.rawValue)|\(e.outcome.rawValue)|\(e.cause.text)|\(e.ref?.text ?? "nil")"
    }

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
        let folder = root.appendingPathComponent("dossier")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(locked.path, 0), 0, "droits retirés")
        defer {
            XCTAssertEqual(chmod(locked.path, 0o755), 0, "droits rétablis")
            try? FileManager.default.removeItem(at: root)
        }
        let missing = root.appendingPathComponent("absent")
        /// Domaine, code et classement réellement obtenus (nil si l'appel réussit).
        func observe(_ body: () throws -> Any?) -> String? {
            do { _ = try body(); return nil } catch {
                let ns = error as NSError
                return "\(ns.domain == NSCocoaErrorDomain ? "Cocoa" : ns.domain) \(ns.code) \(PageShift.isMissingFile(error) ? "absent" : "panne")"
            }
        }
        let fm = FileManager.default
        func date(_ url: URL) throws -> Date? { try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.creationDateKey]).creationDate }
        XCTAssertEqual(observe { try Data(contentsOf: missing) }, "Cocoa 260 absent")
        XCTAssertEqual(observe { try Data(contentsOf: inside) }, "Cocoa 257 panne")
        XCTAssertEqual(observe { try Data(contentsOf: folder) }, "Cocoa 256 panne")
        XCTAssertEqual(observe { try DocumentImporter.sha256(of: missing) }, "Cocoa 4 absent")
        XCTAssertEqual(observe { try DocumentImporter.sha256(of: inside) }, "Cocoa 513 panne")
        XCTAssertEqual(observe { try DocumentImporter.sha256(of: folder) }, "Cocoa 513 panne")
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: missing, includingPropertiesForKeys: nil) }, "Cocoa 260 absent")
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: locked, includingPropertiesForKeys: nil) }, "Cocoa 257 panne")
        XCTAssertEqual(observe { try date(missing) }, "Cocoa 260 absent")
        XCTAssertEqual(observe { try date(inside) }, "Cocoa 257 panne")
        XCTAssertNil(observe { try date(folder) })
        XCTAssertEqual(observe { try fm.attributesOfItem(atPath: missing.path) }, "Cocoa 260 absent")
        XCTAssertEqual(observe { try fm.attributesOfItem(atPath: inside.path) }, "Cocoa 257 panne")
        XCTAssertNil(observe { try fm.attributesOfItem(atPath: folder.path) }, "dossier : réussit")
        XCTAssertEqual(observe { try fm.removeItem(at: missing) }, "Cocoa 4 absent")
        XCTAssertEqual(observe { try fm.removeItem(at: inside) }, "Cocoa 513 panne")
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

    /// L'OCR du document est rouvert : une lecture servie par le cache réussit (sinon `CancellationError`).
    func storeVisionPage(_ model: AppModel, _ id: String) async throws {
        try await model.ocr.store(ocrPage(lines: ["手順"]), documentId: id, pageIndex: 0)
    }
    func ocrIsFree(_ model: AppModel, _ id: String) async -> Bool {
        (try? await model.ocr.page(documentId: id, url: model.storage.url(for: id), pageIndex: 0, engine: "vision")) != nil
    }

    func testSites2And3NominalFailureRemovesTheJournalSilently() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await storeVisionPage(model, doc.id)
            let (plan, _) = try replacementPlan(root, pages: 3)
            await assertThrowsAsync({ try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                throw self.cocoa(NSFileWriteUnknownError)
            } })
            XCTAssertFalse(journalExists(root))
            XCTAssertNil(model.storageRecoveryError)
            XCTAssertTrue(steps.isEmpty)
            let freed = await ocrIsFree(model, doc.id)
            XCTAssertTrue(freed, "OCR libéré")
        }
    }

    func testSite2DatabaseReadFailureKeepsTheJournalAndBlocksWithTheInitialError() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await storeVisionPage(model, doc.id)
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
            let freed = await ocrIsFree(model, doc.id)
            XCTAssertTrue(freed, "OCR libéré")
            XCTAssertTrue(DiagnosticRecorder.shared.errors.contains { $0.contains("\(NSFileWriteUnknownError)") })
            assertFallback("remplacement_lecture_base", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)),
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
            try await storeVisionPage(model, doc.id)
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
            let freed = await ocrIsFree(model, doc.id)
            XCTAssertTrue(freed, "OCR libéré")
            assertFallback("remplacement_journal_non_retire",
                           cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)), documentId: doc.id)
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
            XCTAssertEqual(try pageState(model, doc, card), Self.stateAfterRemovingPage0, "même résultat que sans panne de nettoyage")
            XCTAssertFalse(journalExists(root))
            assertFallback("pdf_temporaire_non_efface", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)),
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
            assertFallback("pdf_temporaire_non_efface", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)),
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
            // E4 L10 : en retrait, la panne est l'unique issue E4 de la racine ; la ligne E3 n'est plus écrite en plus.
            XCTAssertTrue(steps.isEmpty)
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_brouillons_illisibles erreur "
                                      + cause(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError))])
        }
    }

    func testSite5InjectedReadFailureIsCountedEmittedAndRefuses() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let before = try pageState(model, doc, card)
            let hook = SiteHook.install("brouillons.lecture") { throw self.cocoa(NSFileReadNoPermissionError) }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(hook.count("brouillons.lecture"), 1)
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertTrue(steps.isEmpty)
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_brouillons_illisibles erreur "
                                      + cause(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError))])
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
            XCTAssertTrue(steps.isEmpty)
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait_brouillons_illisibles erreur "
                                      + cause(try XCTUnwrap(decodeError(Data("illisible".utf8))))])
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
            assertFallback("brouillons_illisibles", cause: .from(try XCTUnwrap(decodeError(Data("illisible".utf8)))), documentId: doc.id)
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
            // E4 L10 : la suspension est portée par l'issue de la racine `pages_reprise` ; la ligne héritée n'est plus doublée.
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_pdf_absent erreur cause=autre#1"])
            assertNoLegacyDuplicate()
            XCTAssertNotNil(restarted.storageRecoveryError, "même alerte")
            try assertUnshifted(restarted, doc, card)
            assertFallback("remplacement_empreinte_lecture",
                           cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)), documentId: doc.id)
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
            // r8.1 point 8 (P3) : issue E4 de la source réellement absente, retrait du journal réussi (J faux).
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_pdf_absent erreur cause=autre#1"])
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
            // Retrait vraiment échoué : le marqueur de cette tentative est attesté (même numéro que `W`).
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_pdf_absent erreur reprise_requise=1 cause=autre#1"])
            assertNoLegacyDuplicate()
            try assertUnshifted(restarted, doc, card)
            assertFallback("reprise_journal_non_retire",
                           cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)), documentId: doc.id)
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
            // E4 L10 : « déjà absent » connu du retrait → J faux attesté, aucun compteur ; issue exacte de la racine.
            XCTAssertEqual(lastRoot, ["pages_reprise debut", "pages_reprise_pdf_absent erreur cause=autre#1"])
            assertNoLegacyDuplicate()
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
            assertFallback("relance_ia_lecture_base", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)),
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
            assertFallback("rapport_source_non_effacee", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)),
                           documentId: plan.newDocumentId, besidesSeedOCR: true)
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
            let rootHook = SiteHook.install("copies.liste")
            XCTAssertTrue(PageShift.copies().isEmpty)
            XCTAssertEqual(rootHook.count("copies.liste"), 1)
            XCTAssertTrue(steps.isEmpty, "racine absente : silence (filtre vierge)")
            PageShift.fault = nil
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
            XCTAssertEqual(steps.count, 2)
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
            let repaired = PageShift.copies()
            XCTAssertEqual(Set(repaired.map { $0.folder.lastPathComponent }), Set(listed.map { $0.folder.lastPathComponent }))
            XCTAssertEqual(repaired.count, 2)
            XCTAssertTrue(repaired.allSatisfy { $0.manifest != nil }, "réparé : fiches relues")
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
                           cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)), documentId: doc.id)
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
            assertFallback("journal_lecture", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)),
                           documentId: nil)
        }
    }

    func testSite18CorruptJournalRefusesAndEmits() async throws {
        try await withFixture { model, doc, root in
            try Data("journal corrompu".utf8).write(to: markerURL)
            PageShift.setAsideRejectedJournal(model)
            XCTAssertNotNil(model.storageRecoveryError)
            XCTAssertEqual(try Data(contentsOf: markerURL), Data("journal corrompu".utf8))
            let expected = try XCTUnwrap(Result { try JSONDecoder().decode(PageShift.Pending.self, from: Data("journal corrompu".utf8)) }
                .failureValue)
            assertFallback("journal_illisible", cause: .from(expected), documentId: nil)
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
            assertFallback("journal_lecture_base_ancien", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)),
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
            assertFallback("journal_taille_lecture", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)),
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

    // MARK: - Compléments de la revue R2 (R2-CODEX-E3T1-c8ae538.md, point 5)

    /// État après la suppression nominale de la page 0 (même liste que `testRemoveThenRestoreGivesEverythingBack`).
    static let stateAfterRemovingPage0 = [
        "pdf 1", "base 1", "surlignages []", "notes [\"0:Note\"]", "encre [0]", "repères []", "rotations [0]",
        "ocr []", "fichiers [\"ovisocr2-0.md\"]", "rapport [\"0=0\"]", "brouillons [\"0:brouillon 1\"]",
        "carte nil", "fsrs 9/1", "autre [0]"]

    /// Issue observable d'une suppression qui échoue **après** l'écriture du journal (point `pdf.before`).
    struct DurableFailure {
        var state: [String]
        /// Champs utiles du journal laissé (les valeurs propres à chaque montage — transaction, empreintes, tailles
        /// d'un PDF régénéré — sont écartées) ; nil si aucun journal lisible.
        var journal: String?
        var error: String?
        var blocked: Bool
        var cleanupHits: Int
        var residual: Int
        var events: [String]
        /// Octets du journal relevés au crochet de nettoyage (avant la panne éventuelle), puis au retour.
        var journalAtCleanup: Data?
        var journalAfter: Data?
    }

    func failedRemovalAfterJournal(cleanupFails: Bool) async throws -> DurableFailure {
        var outcome: DurableFailure?
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            PageShift.checkpoint = { if $0 == "pdf.before" { throw self.cocoa(NSFileWriteUnknownError) } }
            let marker = markerURL
            var atCleanup: Data?
            let hook = SiteHook.install("pdf_temporaire.retrait") {
                atCleanup = try? Data(contentsOf: marker)
                if cleanupFails { throw self.cocoa(NSFileWriteNoPermissionError) }
            }
            let before = pageEditFolders()
            var thrown: String?
            do { try await PageShift.removePages(model, document: doc, pages: [0]) } catch {
                let ns = error as NSError
                thrown = "\(ns.domain)#\(ns.code)"
            }
            PageShift.checkpoint = nil
            PageShift.fault = nil
            let residual = pageEditFolders().subtracting(before)
            defer { // résidus hors de la racine du montage : retirés sur toute sortie
                for name in residual {
                    try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(name))
                }
            }
            var journal: String?
            if let data = try? Data(contentsOf: markerURL), let p = try? JSONDecoder().decode(PageShift.Pending.self, from: data) {
                let sorted = JSONEncoder()
                sorted.outputFormatting = .sortedKeys
                let mapping = try p.mapping.map { String(decoding: try sorted.encode($0), as: UTF8.self) } ?? "nil"
                journal = "\(p.documentId)|\(p.stage)|\(p.kind ?? "nil")|\(p.version ?? -1)|\(p.oldCount)|\(p.newCount)|\(p.offset)|\(mapping)"
            }
            outcome = DurableFailure(state: try pageState(model, doc, card), journal: journal, error: thrown,
                                     blocked: model.storageRecoveryError != nil, cleanupHits: hook.count("pdf_temporaire.retrait"),
                                     residual: residual.count, events: DiagnosticRecorder.shared.events.map(signature),
                                     journalAtCleanup: atCleanup, journalAfter: try? Data(contentsOf: marker))
        }
        return try XCTUnwrap(outcome)
    }

    func testSite4CleanupFailureAfterADurableJournalMatchesTheNominalFailure() async throws {
        let nominal = try await failedRemovalAfterJournal(cleanupFails: false)
        let faulty = try await failedRemovalAfterJournal(cleanupFails: true)
        XCTAssertNotNil(nominal.journal, "témoin : journal durable et lisible")
        XCTAssertEqual(nominal.error, "\(NSCocoaErrorDomain)#\(NSFileWriteUnknownError)")
        XCTAssertEqual(nominal.cleanupHits, 1)
        XCTAssertEqual(nominal.residual, 0, "nettoyage nominal : aucun résidu")
        XCTAssertTrue(nominal.events.isEmpty)
        XCTAssertEqual(faulty.cleanupHits, 1)
        XCTAssertEqual(faulty.residual, 1, "nettoyage en panne : un résidu")
        XCTAssertEqual(faulty.state, nominal.state)
        for run in [nominal, faulty] {
            let bytes = try XCTUnwrap(run.journalAtCleanup, "journal déjà écrit à la frontière du nettoyage")
            XCTAssertEqual(run.journalAfter, bytes, "mêmes octets au retour : ni réécrit ni abîmé")
            XCTAssertNoThrow(try JSONDecoder().decode(PageShift.Pending.self, from: bytes))
        }
        XCTAssertEqual(faulty.journal, nominal.journal, "mêmes champs utiles d'un montage à l'autre")
        XCTAssertEqual(faulty.error, nominal.error, "même erreur initiale (domaine et code)")
        XCTAssertEqual(faulty.blocked, nominal.blocked)
        XCTAssertEqual(faulty.events, ["pdf_temporaire_non_efface|erreur|pages|repli|\(NSCocoaErrorDomain)#\(NSFileWriteNoPermissionError)|"
                                        + DiagnosticCenter.shared.ref("test-document").text])
    }

    func testSite4BuildFailureWithoutPDFNeverReachesTheCleanup() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try writePDF(model.storage.url(for: doc.id), pages: 3) // ne correspond plus au nombre de pages : buildPDF lève
            let before = try pageState(model, doc, card)
            let hook = SiteHook.install("pdf_temporaire.retrait") { throw self.cocoa(NSFileWriteNoPermissionError) }
            await assertThrowsAsync({ try await PageShift.removePages(model, document: doc, pages: [0]) })
            XCTAssertEqual(hook.count("pdf_temporaire.retrait"), 0)
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertTrue(steps.isEmpty)
        }
    }

    func testSite4RestorationCleanupFailureKeepsTheRestoredResult() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            let original = try pageState(model, doc, card)
            try await PageShift.removePages(model, document: doc, pages: [0])
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            let before = pageEditFolders()
            let hook = SiteHook.install("pdf_temporaire.retrait") { throw self.cocoa(NSFileWriteNoPermissionError) }
            try await PageShift.restorePages(model, document: removed, archiveId: archive)
            PageShift.fault = nil
            XCTAssertEqual(hook.count("pdf_temporaire.retrait"), 1)
            let residual = pageEditFolders().subtracting(before)
            XCTAssertEqual(residual.count, 1)
            for name in residual { try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(name)) }
            XCTAssertEqual(try pageState(model, doc, card), original, "même résultat qu'une restauration nominale")
            XCTAssertFalse(journalExists(root))
            XCTAssertNil(model.storageRecoveryError)
            assertFallback("pdf_temporaire_non_efface", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)),
                           documentId: doc.id)
        }
    }

    // Site 6 : restauration refusée, archive intacte.
    func testSite6CorruptDraftsRefuseRestorationAndKeepTheArchive() async throws {
        try await withFixture { model, doc, root in
            let card = try seed(model, doc)
            try await PageShift.removePages(model, document: doc, pages: [0])
            XCTAssertEqual(lastRoot, ["pages_retrait debut", "pages_retrait succes pages=1"], "action préparatoire")
            let removed = try XCTUnwrap(model.database.document(id: doc.id))
            let archive = try archiveId(model, doc)
            let archiveFolder = root.appendingPathComponent("PageShift").appendingPathComponent(archive)
            func archiveContent() throws -> [String: Data] {
                var content: [String: Data] = [:]
                for case let url as URL in FileManager.default.enumerator(at: archiveFolder, includingPropertiesForKeys: nil) ?? .init()
                where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    content[url.path.replacingOccurrences(of: archiveFolder.path, with: "")] = try Data(contentsOf: url)
                }
                return content
            }
            let archived = try archiveContent()
            XCTAssertFalse(archived.isEmpty)
            let archivedNames = try FileManager.default.contentsOfDirectory(atPath: archiveFolder.path).sorted()
            let file = NoteDraftStore.shared.url(documentId: doc.id)
            try Data("illisible".utf8).write(to: file)
            let before = try pageState(model, doc, card), folders = operationFolders(root)
            DiagnosticRecorder.shared.reset()
            await assertThrowsAsync({ try await PageShift.restorePages(model, document: removed, archiveId: archive) })
            XCTAssertEqual(try pageState(model, doc, card), before)
            XCTAssertEqual(try Data(contentsOf: file), Data("illisible".utf8))
            XCTAssertEqual(operationFolders(root), folders)
            XCTAssertEqual(try archiveContent(), archived, "archive intacte, octet pour octet")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: archiveFolder.path).sorted(), archivedNames)
            XCTAssertFalse(journalExists(root))
            XCTAssertTrue(steps.isEmpty)
            XCTAssertEqual(lastRoot, ["pages_restauration debut", "pages_restauration_brouillons_illisibles erreur "
                                      + cause(try XCTUnwrap(decodeError(Data("illisible".utf8))))])
        }
    }

    // Site 7 : second remplacement réel de même cause, et fusion (cache du survivant).
    func testSite7SecondRealReplacementWithTheSameCauseIsSilent() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc) // un résultat OCR non décodable
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(steps.filter { $0 == "corrections_resultat_illisible" }.count, 1)
            try model.database.save(OCRResultRecord(documentId: plan.newDocumentId, pageIndex: 0, engine: "vision",
                                                    json: Data("non décodable".utf8), durationMs: 1))
            let (second, secondPDF) = try replacementPlan(root, pages: 2, revision: "rév. 3")
            let calls = LockedCounter()
            PageShift.offActorFault.set { _ in calls.add() }
            try await PageShift.withDriveReplacement(model, documentId: plan.newDocumentId, replacement: second) {
                try importer.replace(documentId: plan.newDocumentId, withFileAt: secondPDF, driveRevision: "rév. 3",
                                     replacingInto: second.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            PageShift.offActorFault.set(nil)
            XCTAssertGreaterThanOrEqual(calls.value, 1, "le second remplacement passe bien au site")
            XCTAssertEqual(steps.filter { $0 == "corrections_resultat_illisible" }.count, 1, "même cause, même lancement : silence")
        }
    }

    func testSite7FusionKeepsTheSurvivorCacheAndEmits() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc) // un résultat OCR non décodable sur le document remplacé
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            try model.database.save(LibraryDocument(id: plan.newDocumentId, title: doc.title,
                                                    originalFileName: doc.originalFileName, pageCount: 3, fileSize: 2))
            let survivor = try JSONEncoder().encode(ocrPage(lines: ["survivant"]))
            try model.database.save(OCRResultRecord(documentId: plan.newDocumentId, pageIndex: 2, engine: "vision",
                                                    json: survivor, durationMs: 1))
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            let calls = LockedCounter()
            PageShift.offActorFault.set { _ in calls.add() }
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections,
                                     asideInk: PageShift.asideInkDrawing)
            }
            PageShift.offActorFault.set(nil)
            XCTAssertGreaterThanOrEqual(calls.value, 1, "la fusion passe au site")
            XCTAssertEqual(try model.database.ocrResult(documentId: plan.newDocumentId, pageIndex: 2, engine: "vision")?.json, survivor,
                           "cache du survivant conservé")
            let seedCause = try XCTUnwrap(Result { try JSONDecoder().decode(OCRPage.self, from: Data("OCR retouché".utf8)) }.failureValue)
            assertFallback("corrections_resultat_illisible", cause: .from(seedCause), documentId: doc.id)
        }
    }

    // Site 10 : panne par la reprise.
    func testSite10DatabaseReadFailureOnResumeSkipsTheRelaunch() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, _) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            try writeReplacementJournal(root, oldId: doc.id, oldCount: doc.pageCount, oldSize: doc.fileSize, plan: plan)
            let restarted = try AppModel(root: root)
            DocumentScan.started = []
            let hook = SiteHook.install("relance_ia.lecture_base") { throw self.cocoa(NSFileReadUnknownError) }
            PageShift.reconcile(restarted)
            PageShift.fault = nil
            XCTAssertEqual(hook.count("relance_ia.lecture_base"), 1)
            XCTAssertTrue(DocumentScan.started.isEmpty)
            XCTAssertFalse(journalExists(root))
            assertFallback("relance_ia_lecture_base", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)),
                           documentId: plan.newDocumentId, besidesSeedOCR: true)
        }
    }

    // Site 11 : rapport illisible avec une cible déjà présente (mis de côté, rien d'écrasé).
    func testSite11UnreadableReportWithAnExistingTargetIsKeptAside() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let (plan, newPDF) = try replacementPlan(root, pages: 3)
            let modesDone = trackModeKeys(doc.id, plan.newDocumentId)
            defer { modesDone() }
            let folder = DocumentAnalysisService.folder
            let sourceBytes = Data("rapport illisible".utf8), targetBytes = Data("rapport cible".utf8)
            try sourceBytes.write(to: folder.appendingPathComponent(doc.id + ".json"))
            try targetBytes.write(to: folder.appendingPathComponent(plan.newDocumentId + ".json"))
            let importer = DocumentImporter(storage: model.storage, database: model.database)
            try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                try importer.replace(documentId: doc.id, withFileAt: newPDF, driveRevision: "rév. 2",
                                     replacingInto: plan.newDocumentId, asideCorrections: PageShift.asideCorrections)
            }
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(plan.newDocumentId + ".json")), targetBytes, "cible jamais écrasée")
            let aside = FileManager.default.enumerator(at: root.appendingPathComponent("Conflits-remplacement"), includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.lastPathComponent == doc.id + ".json" } ?? []
            XCTAssertEqual(aside.count, 1)
            XCTAssertEqual(try aside.first.map { try Data(contentsOf: $0) }, sourceBytes, "source mise de côté telle quelle")
            XCTAssertTrue(stepsBesidesSeedOCR.isEmpty)
        }
    }

    // Site 15 : causes rendues indépendantes, réparation, date répétée, distincte, réémise, réparée ; effets en aval.
    func testSite15CorruptManifestCausesMatchTheDecoderAndRepairIsRead() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc, extra: 1)
            let valid = try Data(contentsOf: folders[0].appendingPathComponent("manifest.json"))
            let validSecond = try Data(contentsOf: folders[1].appendingPathComponent("manifest.json"))
            let fixtures = [Data("pas du JSON".utf8), Data("{\"editId\":\"x\"}".utf8)]
            for (folder, bytes) in zip(folders, fixtures) { try bytes.write(to: folder.appendingPathComponent("manifest.json")) }
            let expected = Set(fixtures.map { bytes -> String in
                do { _ = try JSONDecoder().decode(PageShift.Manifest.self, from: bytes); return "décodé" }
                catch { return DiagnosticCause.from(error).text }
            })
            let listed = PageShift.copies()
            _ = PageShift.copies()
            XCTAssertEqual(Set(listed.map { $0.folder.lastPathComponent }), Set(folders.map { $0.lastPathComponent }))
            XCTAssertTrue(listed.allSatisfy { $0.manifest == nil })
            let emitted = DiagnosticRecorder.shared.events.filter { $0.step.description == "copie_fiche_illisible" }
            XCTAssertEqual(Set(emitted.map { $0.cause.text }), expected, "une émission par cause rendue, aucune perdue")
            XCTAssertEqual(emitted.count, expected.count)
            try valid.write(to: folders[0].appendingPathComponent("manifest.json"))
            try validSecond.write(to: folders[1].appendingPathComponent("manifest.json"))
            let repaired = PageShift.copies()
            XCTAssertEqual(repaired.count, 2)
            XCTAssertTrue(repaired.allSatisfy { $0.manifest != nil }, "réparé : relu sans remise à zéro")
            XCTAssertEqual(DiagnosticRecorder.shared.events.count, expected.count)
        }
    }

    func testSite15ManifestReadFailureReemitsAfterReset() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            _ = try await makeCopies(model, doc, extra: 1)
            let hook = SiteHook.install("copie.fiche_lecture") { throw self.cocoa(NSFileReadNoPermissionError) }
            XCTAssertEqual(PageShift.copies().count, 2)
            XCTAssertEqual(hook.count("copie.fiche_lecture"), 2)
            XCTAssertEqual(steps, ["copie_fiche_lecture"])
            DiagnosticOnceFilter.shared.reset()
            _ = PageShift.copies()
            XCTAssertEqual(hook.count("copie.fiche_lecture"), 4)
            XCTAssertEqual(steps, ["copie_fiche_lecture", "copie_fiche_lecture"], "lancement neuf : réémission")
        }
    }

    func testSite15DateFailureIsCappedDistinctReemittedAndRepaired() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc, extra: 1)
            for folder in folders { try FileManager.default.removeItem(at: folder.appendingPathComponent("manifest.json")) }
            var code = NSFileReadNoPermissionError
            let hook = SiteHook.install("copie.date_lecture") { throw self.cocoa(code) }
            XCTAssertEqual(PageShift.copies().count, 2)
            _ = PageShift.copies()
            XCTAssertEqual(hook.count("copie.date_lecture"), 4)
            XCTAssertEqual(steps, ["copie_date_lecture"], "copies et appels répétés : une émission")
            code = NSFileReadUnknownError
            _ = PageShift.copies()
            XCTAssertEqual(hook.count("copie.date_lecture"), 6)
            XCTAssertEqual(DiagnosticRecorder.shared.events.map(signature), [
                "copie_date_lecture|erreur|pages|repli|\(NSCocoaErrorDomain)#\(NSFileReadNoPermissionError)|nil",
                "copie_date_lecture|erreur|pages|repli|\(NSCocoaErrorDomain)#\(NSFileReadUnknownError)|nil",
            ], "avant remise à zéro : une émission par cause")
            DiagnosticOnceFilter.shared.reset()
            _ = PageShift.copies()
            XCTAssertEqual(hook.count("copie.date_lecture"), 8)
            let unknown = "copie_date_lecture|erreur|pages|repli|\(NSCocoaErrorDomain)#\(NSFileReadUnknownError)|nil"
            XCTAssertEqual(DiagnosticRecorder.shared.events.map(signature), [
                "copie_date_lecture|erreur|pages|repli|\(NSCocoaErrorDomain)#\(NSFileReadNoPermissionError)|nil",
                unknown, // cause distincte
                unknown, // lancement neuf : réémission
            ])
            PageShift.fault = nil
            let repaired = PageShift.copies()
            XCTAssertEqual(repaired.count, 2)
            XCTAssertTrue(repaired.allSatisfy { $0.created != .distantPast }, "réparé : date relue")
        }
    }

    /// Effet en aval : une copie sans fiche dont la date ne se lit pas est purgeable tout de suite (`.distantPast`).
    func testSite15DistantPastCopyWithoutManifestIsPurgedAsBefore() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc)
            try FileManager.default.removeItem(at: folders[0].appendingPathComponent("manifest.json"))
            let hook = SiteHook.install("copie.date_lecture") { throw self.cocoa(NSFileReadNoPermissionError) }
            PageShift.purgeExpired(model, now: Date())
            XCTAssertGreaterThanOrEqual(hook.count("copie.date_lecture"), 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folders[0].path), "échéance de secours : purgée")
            XCTAssertEqual(steps.filter { $0 == "copie_date_lecture" }.count, 1)
        }
    }

    /// Effet en aval : une fiche perdue retrouve son propriétaire, jamais un inventaire prétendument intact.
    func testSite15LostManifestIsReassignedWithoutInventory() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc)
            let manifestFile = folders[0].appendingPathComponent("manifest.json")
            try FileManager.default.removeItem(at: manifestFile)
            let hook = SiteHook.install("copie.fiche_lecture")
            try PageShift.synchronizeCopyOwners(model.database)
            XCTAssertEqual(hook.count("copie.fiche_lecture"), 1)
            let rebuilt = try JSONDecoder().decode(PageShift.Manifest.self, from: Data(contentsOf: manifestFile))
            XCTAssertEqual(rebuilt.documentId, doc.id)
            XCTAssertNil(rebuilt.originalHashes, "aucun inventaire inventé")
            XCTAssertTrue(steps.isEmpty, "fiche absente : silence")
        }
    }

    // Site 17 : copies d'un autre document intactes, corrections retirées avant les copies.
    func testSite17OtherDocumentsCopiesStayAndCorrectionsGoFirst() async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            let folders = try await makeCopies(model, doc)
            let other = folders[0].deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            var manifest = try JSONDecoder().decode(PageShift.Manifest.self, from: Data(contentsOf: folders[0].appendingPathComponent("manifest.json")))
            manifest.editId = other.lastPathComponent
            manifest.documentId = "autre-document"
            try JSONEncoder().encode(manifest).write(to: other.appendingPathComponent("manifest.json"))
            try CorrectionAsideStore.shared.keep(pageIndex: 0, engine: "vision", entries: [KeptCorrection(original: "a", corrected: "b")],
                                                 documentId: doc.id, sourceDocumentId: doc.id)
            var correctionsAtRemoval: Int?
            let hook = SiteHook.install("copie.retrait") {
                correctionsAtRemoval = CorrectionAsideStore.shared.pendingCorrections(documentId: doc.id, pageIndex: 0, engine: "vision").count
                throw self.cocoa(NSFileWriteNoPermissionError)
            }
            PageShift.removeCopies(documentId: doc.id)
            XCTAssertEqual(hook.count("copie.retrait"), 1, "seule la copie du document visé")
            XCTAssertEqual(correctionsAtRemoval, 0, "corrections retirées avant les copies")
            XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "copie d'un autre document intacte")
            XCTAssertTrue(FileManager.default.fileExists(atPath: folders[0].path), "copie en panne gardée")
            assertFallback("copie_document_supprime_non_effacee",
                           cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)), documentId: doc.id)
        }
    }

    // Site 18 : vrai refus de lecture constaté par l'API, après la garde.
    func testSite18RealPermissionDeniedAfterTheGuardRefusesAndEmits() async throws {
        try await withFixture { model, doc, root in
            try writePagesJournal(model, doc)
            let bytes = try Data(contentsOf: markerURL)
            let folder = root.path
            var chmodResult: Int32?
            var restored: Int32?
            do {
                defer { restored = chmod(folder, 0o755) } // toute sortie de la portée rétablit les droits
                let hook = SiteHook.install("journal.lecture") { chmodResult = chmod(folder, 0) }
                PageShift.setAsideRejectedJournal(model)
                PageShift.fault = nil
                XCTAssertEqual(hook.count("journal.lecture"), 1)
            }
            XCTAssertEqual(restored, 0, "droits rétablis")
            XCTAssertEqual(chmodResult, 0, "droits retirés au crochet")
            XCTAssertNotNil(model.storageRecoveryError, "refus constaté")
            XCTAssertEqual(try Data(contentsOf: markerURL), bytes)
            assertFallback("journal_lecture", cause: .from(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)),
                           documentId: nil)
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

extension Result {
    var failureValue: Failure? { if case .failure(let error) = self { return error } else { return nil } }
}

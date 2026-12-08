// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import OCRKit
import PDFKit
import ReaderCore
import ReviewKit
import XCTest

/// E4 lot L10 (`E4-L10-CONTRAT.md` r7 § 6) : effets comparés à la base fixe `ea5c8fe`, pas à un instantané réécrit avec
/// le code. Ce fichier n'emploie que l'API de la base : `scripts/comparer_effets_pageshift.py` le copie dans une copie de
/// travail de `ea5c8fe`, le joue des deux côtés et compare les instantanés normalisés. Sans `KYOKASHO_EFFETS_DIR`,
/// l'essai est ignoré (rien n'est écrit). Ce qui n'existe qu'ici (contexte Drive, issue E4 par racine) passe par
/// `EffectsHeadProbe`, dont seule la copie de travail L10 fournit la conformité.
@MainActor protocol EffectsHeadProbe: AnyObject {
    /// Racines E4 créées pendant le scénario : fermeture, fins en trop et lignes, écrites dans `dest/e4.txt`.
    func dumpE4(_ dest: URL) throws
    /// Même conclusion que `importFromDrive` : vrai `withDriveReplacement` **avec** contexte, puis racine `drive_import`.
    func driveWithContext<T>(_ model: AppModel, documentId: String, replacement: PageShift.DriveReplacement?,
                             operation: @escaping () async throws -> T) async throws -> T
}

/// Bras réellement atteints : compteur partagé avec la panne hors du fil principal.
final class EffectHits: @unchecked Sendable {
    static let shared = EffectHits()
    private let lock = NSLock()
    private var n = 0
    func hit() { lock.withLock { n += 1 } }
    func reset() { lock.withLock { n = 0 } }
    var count: Int { lock.withLock { n } }
}

@MainActor final class EffectLatch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func open() { isOpen = true; waiters.forEach { $0.resume() }; waiters = [] }
    func wait() async { if isOpen { return }; await withCheckedContinuation { waiters.append($0) } }
}

extension PageShiftRecoveryTests {
    static let effectCheckpoints = ["build.after", "cards.after", "cards.before", "complete.before",
                                    "corrections.decodage", "database.after", "database.before", "drafts.after",
                                    "drafts.before", "files.backup", "files.before", "files.installed", "journal.after",
                                    "journal.before", "modes.after", "modes.before", "pdf.after", "pdf.before",
                                    "purge.database", "report.after", "report.before"]
    static let effectFaults = ["remplacement.lecture_base", "remplacement.retrait_journal", "pdf_temporaire.retrait",
                               "brouillons.lecture", "reprise.retrait_journal", "relance_ia.lecture_base",
                               "remplacement.empreinte", "rapport.retrait_source", "copies.liste",
                               "copie.fiche_lecture", "copie.date_lecture", "copie.retrait", "journal.lecture",
                               "journal.lecture_ancien", "journal.lecture_nouveau", "journal.taille"]

    /// Mode Drive du scénario : sans contexte (base et appel direct) ou avec contexte (copie L10 seulement).
    @MainActor static var effectsDriveWithContext = false

    enum EffectArm {
        case nominal, checkpoint(String), cancel(String), fault(String, Int), offActorFault(Int)
        case documentOpen, backupInProgress, sqlFails(String)

        var name: String {
            switch self {
            case .nominal: "nominal"
            case .checkpoint(let p): "coupure@\(p)"
            case .cancel(let p): "annulation@\(p)"
            case .fault(let s, let c): "panne\(c)@\(s)"
            case .offActorFault(let c): "panne\(c)@corrections.decodage-hors-fil"
            case .documentOpen: "garde-document-ouvert"
            case .backupInProgress: "garde-sauvegarde"
            case .sqlFails(let s): "sql-\(s.lowercased())"
            }
        }

        static var all: [EffectArm] {
            var arms: [EffectArm] = [.nominal, .documentOpen, .backupInProgress,
                                     .cancel("journal.after"), .cancel("database.after"),
                                     .offActorFault(NSFileReadCorruptFileError), .offActorFault(NSFileNoSuchFileError)]
            arms += PageShiftRecoveryTests.effectCheckpoints.map { .checkpoint($0) }
            for site in PageShiftRecoveryTests.effectFaults {
                arms += [.fault(site, NSFileReadCorruptFileError), .fault(site, NSFileNoSuchFileError)]
            }
            return arms
        }
        /// Import d'un cours neuf ou déjà présent : `PageShift` n'y est pas ; pannes réelles de la base seulement.
        static var importOnly: [EffectArm] { [.nominal, .sqlFails("INSERT"), .sqlFails("UPDATE")] }
    }

    typealias EffectStep = (PageShiftRecoveryTests, AppModel, LibraryDocument, URL) async throws -> Void

    struct EffectKind {
        let name: String
        var drive = false
        var arms: [EffectArm] = EffectArm.all
        var setup: EffectStep = { _, _, _, _ in }
        let act: EffectStep
    }

    /// Appel Drive du scénario : sans contexte, ou avec contexte si le mode le demande et que la copie le fournit.
    func effectDrive<T>(_ model: AppModel, _ documentId: String, _ plan: PageShift.DriveReplacement?,
                        _ operation: @escaping () async throws -> T) async throws -> T {
        if Self.effectsDriveWithContext, let probe = self as? EffectsHeadProbe {
            return try await probe.driveWithContext(model, documentId: documentId, replacement: plan, operation: operation)
        }
        return try await PageShift.withDriveReplacement(model, documentId: documentId, replacement: plan, operation: operation)
    }

    static var effectKinds: [EffectKind] {
        [
            EffectKind(name: "retrait", act: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration", setup: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, doc, _ in
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: try t.archiveId(model, doc))
            }),
            EffectKind(name: "ajout", setup: { t, _, _, root in
                try t.writePDF(root.appendingPathComponent("input.pdf"), pages: 4)
            }, act: { _, model, doc, root in
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: 4)
            }),
            EffectKind(name: "drive", drive: true, setup: { t, _, _, root in try t.driveSource(root, pages: 3) },
                       act: { t, model, doc, root in
                let plan = try t.drivePlan(root)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try await t.effectDrive(model, doc.id, plan) {
                    try importer.replace(documentId: doc.id, withFileAt: plan.source, driveRevision: "rév. 2",
                                         replacingInto: plan.newDocumentId)
                }
            }),
            // PDF de la nouvelle version absent au moment de `complete` : vraie garde PDF par l'appel direct.
            EffectKind(name: "drive-pdf-absent", drive: true, setup: { t, _, _, root in try t.driveSource(root, pages: 3) },
                       act: { t, model, doc, root in
                let plan = try t.drivePlan(root)
                _ = try await t.effectDrive(model, doc.id, plan) { try FileManager.default.removeItem(at: plan.source) }
            }),
            // Même PDF (empreinte = identifiant) : vrai `replace` sans plan dans `withDriveReplacement`.
            EffectKind(name: "drive-identique", drive: true, setup: { t, model, _, root in
                try t.driveSource(root, pages: 3)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try importer.importFile(at: root.appendingPathComponent("drive.pdf"), driveFileId: "fichier-drive",
                                            driveRevision: "1")
            }, act: { t, model, _, root in
                let source = root.appendingPathComponent("drive.pdf")
                let id = try DocumentImporter.sha256(of: source)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try await t.effectDrive(model, id, nil) {
                    try importer.replace(documentId: id, withFileAt: source, driveRevision: "rév. 2", replacingInto: id)
                }
            }),
            // Cours neuf, puis déjà présent par empreinte : l'app appelle l'importeur sans `withDriveReplacement`.
            EffectKind(name: "drive-neuf", arms: EffectArm.importOnly, setup: { t, _, _, root in
                try t.driveSource(root, pages: 3)
            }, act: { _, model, _, root in
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try importer.importFile(at: root.appendingPathComponent("drive.pdf"), driveFileId: "fichier-drive",
                                            driveRevision: "1")
            }),
            EffectKind(name: "drive-deja-present", arms: EffectArm.importOnly, setup: { t, model, _, root in
                try t.driveSource(root, pages: 3)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try importer.importFile(at: root.appendingPathComponent("drive.pdf"))
            }, act: { _, model, _, root in
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try importer.importFile(at: root.appendingPathComponent("drive.pdf"), driveFileId: "fichier-drive",
                                            driveRevision: "1")
            }),
        ]
    }

    func driveSource(_ root: URL, pages: Int, name: String = "drive.pdf") throws {
        let (_, merged) = try replacementPlan(root, pages: pages)
        try FileManager.default.moveItem(at: merged, to: root.appendingPathComponent(name))
    }

    /// Plan Drive rebâti depuis un fichier au nom fixe (le nom tiré au hasard par `replacementPlan` ne sort pas).
    func drivePlan(_ root: URL, name: String = "drive.pdf", pages: Int = 3) throws -> PageShift.DriveReplacement {
        let source = root.appendingPathComponent(name)
        let size = Int64(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        return PageShift.DriveReplacement(source: source, newDocumentId: try DocumentImporter.sha256(of: source),
                                          pageCount: pages, fileSize: size, driveRevision: "rév. 2")
    }

    func dumpEffects(_ name: String, _ phase: String, model: AppModel, root: URL, thrown: Error?, scans: Int,
                     hits: Int?) throws {
        guard let out = ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] else { return }
        let dest = URL(fileURLWithPath: out).appendingPathComponent(name).appendingPathComponent(phase)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: root, to: dest.appendingPathComponent("racine"))
        var lines = [
            "erreur " + (thrown.map { "\(String(reflecting: type(of: $0))) \($0)" } ?? "aucune"),
            "message " + (model.storageRecoveryError ?? "aucun"),
            "analyses_lancees \(DocumentScan.started.count - scans)",
        ]
        if let hits { lines.append("bras_atteint \(hits)") }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("issue.txt"))
        // Lignes E3 depuis le début du scénario : anciennes lignes, puis replis typés (étape, issue, cause).
        let e3 = DiagnosticRecorder.shared.errors.map { "ligne \($0)" }
            + DiagnosticRecorder.shared.events.map { "repli \($0.step) \($0.outcome.rawValue) cause=\($0.cause.text)" }
        try Data((e3.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("e3.txt"))
        try (self as? EffectsHeadProbe)?.dumpE4(dest)
    }

    func arm(_ arm: EffectArm, model: AppModel, doc: LibraryDocument) throws {
        let hits = EffectHits.shared
        switch arm {
        case .nominal: break
        case .checkpoint(let point):
            PageShift.checkpoint = { if $0 == point { hits.hit(); throw PowerLoss.simulated } }
        case .cancel(let point):
            PageShift.checkpoint = { if $0 == point { hits.hit(); throw CancellationError() } }
        case .fault(let site, let code):
            PageShift.fault = { if $0 == site { hits.hit(); throw NSError(domain: NSCocoaErrorDomain, code: code) } }
        case .offActorFault(let code):
            PageShift.offActorFault.set { _ in hits.hit(); throw NSError(domain: NSCocoaErrorDomain, code: code) }
        case .documentOpen: model.openDocumentId = doc.id; hits.hit()
        case .backupInProgress: LibraryBackupService.inProgress = true; hits.hit()
        case .sqlFails(let statement):
            try model.database.writer.write {
                try $0.execute(sql: "CREATE TRIGGER essaiPanne BEFORE \(statement) ON document BEGIN SELECT RAISE(ABORT, 'essai'); END")
            }
        }
    }

    func disarm(model: AppModel) throws {
        PageShift.checkpoint = nil
        PageShift.fault = nil
        PageShift.offActorFault.set(nil)
        model.openDocumentId = nil
        LibraryBackupService.inProgress = false
        try model.database.writer.write { try $0.execute(sql: "DROP TRIGGER IF EXISTS essaiPanne") }
    }

    /// Un scénario : action sous le bras, puis deux reprises (lancement puis « Réessayer »), un instantané après chacune.
    /// `bras_atteint` : nombre de fois où le bras a réellement agi (les déclencheurs SQL : erreur `essai` reçue).
    func runEffect(_ name: String, arm a: EffectArm, setup: @escaping (AppModel, LibraryDocument, URL) async throws -> Void,
                   act: @escaping (AppModel, LibraryDocument, URL) async throws -> Void) async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await setup(model, doc, root)
            DiagnosticRecorder.shared.reset()
            let scans = DocumentScan.started.count
            EffectHits.shared.reset()
            try self.arm(a, model: model, doc: doc)
            var thrown: Error?
            do { try await act(model, doc, root) } catch { thrown = error }
            try disarm(model: model)
            var hits = EffectHits.shared.count
            if case .sqlFails = a, let thrown, "\(thrown)".contains("essai") { hits += 1 }
            try dumpEffects(name, "1-action", model: model, root: root, thrown: thrown, scans: scans, hits: hits)
            PageShift.reconcile(model)
            try dumpEffects(name, "2-reprise", model: model, root: root, thrown: nil, scans: scans, hits: nil)
            PageShift.reconcile(model)
            try dumpEffects(name, "3-reprise", model: model, root: root, thrown: nil, scans: scans, hits: nil)
        }
    }

    /// Matrice entière ; `driveOnly` : familles Drive seulement (rejouées avec contexte par la copie L10).
    func runEffectsMatrix(prefix: String, driveOnly: Bool) async throws {
        for kind in Self.effectKinds where !driveOnly || kind.drive {
            for a in kind.arms {
                try await runEffect("\(prefix)\(kind.name)-\(a.name)", arm: a,
                                    setup: { try await kind.setup(self, $0, $1, $2) },
                                    act: { try await kind.act(self, $0, $1, $2) })
            }
        }
        for (name, scenario) in effectInterleavings {
            try await runEffect("\(prefix)entrelacement-\(name)", arm: .nominal, setup: { _, _, _ in },
                                act: { try await scenario(self, $0, $1, $2) })
        }
    }

    func testEffetsComparesALaBase() async throws {
        guard ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] != nil else {
            throw XCTSkip("comparaison à la base : lancée par scripts/comparer_effets_pageshift.py")
        }
        Self.effectsDriveWithContext = false
        try await runEffectsMatrix(prefix: "", driveOnly: false)
        // Reprises seules, depuis un journal posé à la main.
        for stage in ["cards", "report", "files"] {
            try await runEffect("journal-ancien-\(stage)", arm: .nominal,
                                setup: { _, _, root in try self.marker(root, stage: stage) }, act: { _, _, _ in })
        }
        try await runEffect("journal-illisible", arm: .nominal, setup: { _, _, root in
            try Data("{".utf8).write(to: root.appendingPathComponent("page-shift.json"))
        }, act: { _, _, _ in })
        for absent in [false, true] {
            try await runEffect("journal-remplacement\(absent ? "-pdf-absent" : "")", arm: .nominal, setup: { model, doc, root in
                try self.driveSource(root, pages: 3)
                let plan = try self.drivePlan(root)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try self.writeReplacementJournal(root, oldId: doc.id, oldCount: current.pageCount,
                                                 oldSize: current.fileSize, plan: plan)
                if absent { try FileManager.default.removeItem(at: plan.source) }
            }, act: { _, _, _ in })
        }
    }

    // MARK: Entrelacements A/B (contrat § 6), rejoués à l'identique des deux côtés

    func effectSecondDocument(_ model: AppModel) throws -> LibraryDocument {
        let docB = LibraryDocument(id: "document-b", title: "B", originalFileName: "b.pdf", pageCount: 2, fileSize: 1)
        try model.database.save(docB)
        try writePDF(model.storage.url(for: docB.id), pages: 2)
        return docB
    }

    /// B passe ses gardes pendant l'attente de A puis se gare ; A écrit son journal ; l'opération de A relâche B, attend
    /// `resumeA` (par défaut la fin de B), puis exécute `operationA`. Les erreurs de A et de B sont avalées (effets seuls).
    func effectInterleave(_ model: AppModel, docA: LibraryDocument, planA: PageShift.DriveReplacement,
                          docB: LibraryDocument, planB: PageShift.DriveReplacement, resumeA: EffectLatch? = nil,
                          operationA: @escaping () async throws -> Int = { 1 },
                          operationB: @escaping () async throws -> Int) async -> () async -> Void {
        let parked = EffectLatch(), release = EffectLatch(), doneB = EffectLatch()
        model.onDrain = {
            model.onDrain = { model.onDrain = nil; parked.open(); await release.wait() }
            Task { @MainActor in
                _ = try? await self.effectDrive(model, docB.id, planB, operationB)
                PageShift.checkpoint = nil
                doneB.open()
            }
            await parked.wait()
        }
        _ = try? await effectDrive(model, docA.id, planA) {
            release.open()
            await (resumeA ?? doneB).wait()
            return try await operationA()
        }
        return { await doneB.wait() }
    }

    var effectInterleavings: [(String, EffectStep)] {
        [
            ("b-garde-son-journal-a-echoue-au-journal", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                try t.driveSource(root, pages: 3, name: "drive-a.pdf")
                try t.driveSource(root, pages: 4, name: "drive-b.pdf")
                let planA = try t.drivePlan(root, name: "drive-a.pdf", pages: 3)
                let planB = try t.drivePlan(root, name: "drive-b.pdf", pages: 4)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                model.onDrain = {
                    model.onDrain = nil
                    PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                    _ = try? await t.effectDrive(model, docB.id, planB) {
                        try importer.replace(documentId: docB.id, withFileAt: planB.source, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId)
                    }
                    PageShift.checkpoint = { name in if name == "journal.before" { throw PowerLoss.simulated } }
                }
                PageShift.fault = { if $0 == "remplacement.retrait_journal" {
                    throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) } }
                _ = try? await t.effectDrive(model, docA.id, planA) { 1 }
                PageShift.checkpoint = nil
                PageShift.fault = nil
            }),
            ("a-finit-le-journal-de-b", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                try t.driveSource(root, pages: 3, name: "drive-a.pdf")
                try t.driveSource(root, pages: 5, name: "drive-b.pdf")
                let planA = try t.drivePlan(root, name: "drive-a.pdf", pages: 3)
                let planB = try t.drivePlan(root, name: "drive-b.pdf", pages: 5)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                let finishB = await t.effectInterleave(model, docA: docA, planA: planA, docB: docB, planB: planB) {
                    _ = try importer.replace(documentId: docB.id, withFileAt: planB.source, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId)
                    PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                    return 1
                }
                await finishB()
            }),
            ("a-atteint-le-pdf-absent-de-b", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                try t.driveSource(root, pages: 3, name: "drive-a.pdf")
                try t.driveSource(root, pages: 5, name: "drive-b.pdf")
                let planA = try t.drivePlan(root, name: "drive-a.pdf", pages: 3)
                let planB = try t.drivePlan(root, name: "drive-b.pdf", pages: 5)
                let resumeA = EffectLatch(), resumeB = EffectLatch()
                let finishB = await t.effectInterleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                       resumeA: resumeA) {
                    try FileManager.default.removeItem(at: planB.source)
                    resumeA.open()
                    await resumeB.wait()
                    return 1
                }
                resumeB.open()
                await finishB()
            }),
            ("preuve-de-a-remplacee-par-b", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                try t.driveSource(root, pages: 3, name: "drive-a.pdf")
                try t.driveSource(root, pages: 5, name: "drive-b.pdf")
                let planA = try t.drivePlan(root, name: "drive-a.pdf", pages: 3)
                let planB = try t.drivePlan(root, name: "drive-b.pdf", pages: 5)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                let finishB = await t.effectInterleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                       operationA: {
                    PageShift.fault = { if $0 == "remplacement.retrait_journal" {
                        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) } }
                    throw PowerLoss.simulated
                }) {
                    _ = try importer.replace(documentId: docB.id, withFileAt: planB.source, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId)
                    PageShift.checkpoint = { name in if name == "database.after" { throw PowerLoss.simulated } }
                    return 1
                }
                PageShift.fault = nil
                await finishB()
            }),
        ]
    }
}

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
    /// `thrown` : erreur reçue par l'action (cause E4 attendue sur sa racine).
    func dumpE4(_ dest: URL, thrown: Error?) throws
    /// Même conclusion que `importFromDrive` : vrai `withDriveReplacement` **avec** contexte, puis racine `drive_import`.
    func driveWithContext<T>(_ model: AppModel, documentId: String, replacement: PageShift.DriveReplacement?,
                             operation: @escaping () async throws -> T) async throws -> T
    /// Cours neuf ou déjà présent, comme `importFromDrive` sans cours existant : E avant `perform`, vrai importeur.
    func newCourseWithContext(_ importer: DocumentImporter, _ source: URL) throws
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

/// Empreintes déclarées par nom pendant un scénario (document du harnais, sources Drive).
final class EffectHashes: @unchecked Sendable {
    static let shared = EffectHashes()
    private let lock = NSLock()
    private var stored: [(name: String, sha: String)] = []
    func declare(_ name: String, _ sha: String) {
        lock.withLock { if !stored.contains(where: { $0 == (name, sha) }) { stored.append((name, sha)) } }
    }
    func reset() { lock.withLock { stored = [] } }
    var all: [(name: String, sha: String)] { lock.withLock { stored } }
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
        /// Document visé par l'action (garde « document ouvert » posée sur lui, pas sur le document du harnais).
        var target: (AppModel, LibraryDocument, URL) throws -> String = { _, doc, _ in doc.id }
        /// Bras armé pendant la **première reprise** au lieu de l'action (journal laissé par `setup`).
        var armsResume = false
        var setup: EffectStep = { _, _, _, _ in }
        var act: EffectStep = { _, _, _, _ in }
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
            EffectKind(name: "drive-identique", drive: true, arms: EffectArm.all + [.sqlFails("UPDATE")],
                       target: { _, _, root in try DocumentImporter.sha256(of: root.appendingPathComponent("drive.pdf")) },
                       setup: { t, model, _, root in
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
            EffectKind(name: "drive-neuf", drive: true, arms: EffectArm.importOnly, setup: { t, _, _, root in
                try t.driveSource(root, pages: 3)
            }, act: { t, model, _, root in try t.effectNewCourse(model, root) }),
            EffectKind(name: "drive-deja-present", drive: true, arms: EffectArm.importOnly, setup: { t, model, _, root in
                try t.driveSource(root, pages: 3)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try importer.importFile(at: root.appendingPathComponent("drive.pdf"))
            }, act: { t, model, _, root in try t.effectNewCourse(model, root) }),
            // Journal de ce remplacement altéré pendant l'opération : corrompu sur place, disparu, remplacé.
            EffectKind(name: "drive-journal-corrompu", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let plan = try t.drivePlan(root), marker = t.markerURL
                _ = try await t.effectDrive(model, doc.id, plan) {
                    let handle = try FileHandle(forWritingTo: marker)
                    try handle.truncate(atOffset: 0)
                    try handle.write(contentsOf: Data("{".utf8))
                    try handle.close()
                }
            }),
            EffectKind(name: "drive-journal-disparu", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let plan = try t.drivePlan(root), marker = t.markerURL
                _ = try await t.effectDrive(model, doc.id, plan) { try FileManager.default.removeItem(at: marker) }
            }),
            EffectKind(name: "drive-journal-remplace", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let plan = try t.drivePlan(root), marker = t.markerURL
                _ = try await t.effectDrive(model, doc.id, plan) { try Data("{".utf8).write(to: marker, options: .atomic) }
            }),
            // Gardes de données aux sites obligatoires : lecture qui aboutit à faux, lecture qui lève.
            EffectKind(name: "retrait-garde-finale-fausse", arms: [.nominal], act: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "build.after" { try t.effectSetPageCount(model, doc.id, 7) } }
                defer { PageShift.checkpoint = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "retrait-lecture-finale-levee", arms: [.nominal], act: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "build.after" { try t.effectRename(model, "document", "documentCache") } }
                defer { PageShift.checkpoint = nil; try? t.effectRename(model, "documentCache", "document") }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration-plan-different", arms: [.nominal], setup: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, doc, _ in
                let archive = try t.archiveId(model, doc)
                PageShift.checkpoint = { if $0 == "build.after" { try t.effectExtraCard(model, archive) } }
                defer { PageShift.checkpoint = nil }
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            EffectKind(name: "restauration-lecture-plan-levee", arms: [.nominal], setup: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, doc, _ in
                let archive = try t.archiveId(model, doc)
                PageShift.checkpoint = { if $0 == "build.after" { try t.effectRename(model, "pageEdit", "pageEditCache") } }
                defer { PageShift.checkpoint = nil; try? t.effectRename(model, "pageEditCache", "pageEdit") }
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            // Annulation réelle de la tâche avant tout effet (site admissible) ; gardes différées du retrait.
            EffectKind(name: "retrait-tache-annulee", arms: [.nominal], act: { _, model, doc, _ in
                let task = Task { @MainActor in try await PageShift.removePages(model, document: doc, pages: [0]) }
                task.cancel()
                try await task.value
            }),
            EffectKind(name: "retrait-garde-lecture-ia", arms: [.nominal], act: { _, model, doc, _ in
                model.onDrain = { AITaskCenter.shared.jobs = [.init(key: "scan|\(doc.id)")] }
                defer { AITaskCenter.shared.jobs = []; model.onDrain = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "retrait-garde-occupe-apres-preparation", arms: [.nominal], act: { _, model, doc, _ in
                PageShift.checkpoint = { if $0 == "build.after" { model.openDocumentId = doc.id } }
                defer { PageShift.checkpoint = nil; model.openDocumentId = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            // Gardes de la table § 3 encore à jouer à la base : opération en cours (document tenu par un vrai appel
            // suspendu, ou journal présent), reprise en attente avant et après préparation, IA après l'attente Drive,
            // bases indisponibles, insertion incohérente, copie de restauration absente ou altérée.
            EffectKind(name: "retrait-operation-en-cours", arms: [.nominal], act: { t, model, doc, _ in
                try await t.effectHolding(model, doc.id) { try await PageShift.removePages(model, document: doc, pages: [0]) }
            }),
            EffectKind(name: "drive-operation-en-cours", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                try await t.effectHolding(model, doc.id) { try await t.effectReplace(model, doc, root) }
            }),
            EffectKind(name: "drive-journal-present", drive: true, arms: [.nominal], setup: { t, _, _, root in
                try t.driveSource(root, pages: 3)
                try t.marker(root, stage: "cards")
            }, act: { t, model, doc, root in try await t.effectReplace(model, doc, root) }),
            EffectKind(name: "drive-garde-lecture-ia", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                model.onDrain = { AITaskCenter.shared.jobs = [.init(key: "scan|\(doc.id)")] }
                defer { AITaskCenter.shared.jobs = []; model.onDrain = nil }
                try await t.effectReplace(model, doc, root)
            }),
            EffectKind(name: "retrait-reprise-en-attente", arms: [.nominal], setup: { t, _, _, root in
                try t.marker(root, stage: "cards")
            }, act: { _, model, doc, _ in try await PageShift.removePages(model, document: doc, pages: [0]) }),
            EffectKind(name: "retrait-occupe-journal-apres-preparation", arms: [.nominal], act: { t, model, doc, root in
                PageShift.checkpoint = { if $0 == "build.after" { try t.marker(root, stage: "cards") } }
                defer { PageShift.checkpoint = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "ajout-bases-indisponibles", arms: [.nominal], setup: { t, _, _, root in
                try t.writePDF(root.appendingPathComponent("input.pdf"), pages: 4)
            }, act: { _, model, doc, root in
                model.persistentStorageAvailable = false
                defer { model.persistentStorageAvailable = true }
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: 4)
            }),
            EffectKind(name: "retrait-bases-indisponibles", arms: [.nominal], act: { _, model, doc, _ in
                model.persistentStorageAvailable = false
                defer { model.persistentStorageAvailable = true }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration-bases-indisponibles", arms: [.nominal], setup: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, doc, _ in
                let archive = try t.archiveId(model, doc)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                model.persistentStorageAvailable = false
                defer { model.persistentStorageAvailable = true }
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            EffectKind(name: "ajout-insertion-incoherente", arms: [.nominal], setup: { t, _, _, root in
                try t.writePDF(root.appendingPathComponent("input.pdf"), pages: 4)
            }, act: { _, model, doc, root in
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: doc.pageCount)
            }),
            EffectKind(name: "restauration-copie-absente", arms: [.nominal], setup: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, doc, root in
                let archive = try t.archiveId(model, doc)
                try FileManager.default.removeItem(at: root.appendingPathComponent("PageShift/\(archive)/original.pdf"))
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            EffectKind(name: "restauration-copie-alteree", arms: [.nominal], setup: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, doc, root in
                let archive = try t.archiveId(model, doc)
                let original = root.appendingPathComponent("PageShift/\(archive)/original.pdf")
                try (try Data(contentsOf: original) + Data("altéré".utf8)).write(to: original)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            // Reprises : journal v2 ; bases indisponibles ; PDF Drive absent dont le retrait du journal échoue.
            EffectKind(name: "journal-v2", arms: [.nominal], setup: { t, model, doc, root in
                try await t.interruptedApply(model, doc, root, at: "journal.after")
                var p = try t.journal(root)
                p.version = 2
                p.cardPages = p.cardTargets?.compactMapValues { $0 }
                p.cardTargets = nil
                p.mapping = nil
                p.expectedLayoutVersion = nil
                try t.writeJournal(p, root)
            }),
            EffectKind(name: "reprise-bases-indisponibles", arms: [.nominal], setup: { t, _, _, root in
                try t.marker(root, stage: "cards")
            }, act: { _, model, _, _ in
                model.persistentStorageAvailable = false
                defer { model.persistentStorageAvailable = true }
                PageShift.reconcile(model)
            }),
            EffectKind(name: "journal-remplacement-pdf-absent-retrait", arms: [.nominal, .fault("reprise.retrait_journal", 513)],
                       armsResume: true, setup: { t, model, doc, root in
                try t.driveSource(root, pages: 3)
                let plan = try t.drivePlan(root)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try t.writeReplacementJournal(root, oldId: doc.id, oldCount: current.pageCount,
                                              oldSize: current.fileSize, plan: plan)
                try FileManager.default.removeItem(at: plan.source)
            }),
            // Reprises sous chaque bras : journal laissé par une coupure (retrait, puis remplacement Drive).
            EffectKind(name: "reprise-retrait", armsResume: true, setup: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "database.after" { throw PowerLoss.simulated } }
                defer { PageShift.checkpoint = nil }
                _ = try? await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "reprise-drive", armsResume: true, setup: { t, model, doc, root in
                try t.driveSource(root, pages: 3)
                let plan = try t.drivePlan(root)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                PageShift.checkpoint = { if $0 == "cards.after" { throw PowerLoss.simulated } }
                defer { PageShift.checkpoint = nil }
                _ = try? await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                    try importer.replace(documentId: doc.id, withFileAt: plan.source, driveRevision: "rév. 2",
                                         replacingInto: plan.newDocumentId)
                }
            }),
            // Reprise : synchronisation qui lève après retrait du journal ; ancien journal dont la lecture SQL lève.
            EffectKind(name: "reprise-synchronisation-levee", arms: [.nominal], setup: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "database.after" { throw PowerLoss.simulated } }
                defer { PageShift.checkpoint = nil }
                _ = try? await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, _, _ in
                PageShift.checkpoint = { if $0 == "complete.before" { try t.effectRename(model, "pageEdit", "pageEditCache") } }
                PageShift.reconcile(model)
                PageShift.checkpoint = nil
                try t.effectRename(model, "pageEditCache", "pageEdit")
            }),
            EffectKind(name: "reprise-ancien-journal-lecture-levee", arms: [.nominal], setup: { t, model, doc, root in
                let removed = try XCTUnwrap(model.database.document(id: doc.id))
                let old = PageShift.Pending(documentId: doc.id, offset: 1, oldCount: 1, oldSize: removed.fileSize,
                                            newCount: 2, newSize: 1, stage: "db")
                try t.writePDF(model.storage.url(for: doc.id), pages: 1)
                try JSONEncoder().encode(old).write(to: t.markerURL)
            }, act: { t, model, _, _ in
                try t.effectRename(model, "document", "documentCache")
                PageShift.reconcile(model)
                try t.effectRename(model, "documentCache", "document")
            }),
        ]
    }

    /// Remplacement Drive du scénario (vrai importeur), avec ou sans contexte selon le mode.
    func effectReplace(_ model: AppModel, _ doc: LibraryDocument, _ root: URL) async throws {
        let plan = try drivePlan(root)
        let importer = DocumentImporter(storage: model.storage, database: model.database)
        _ = try await effectDrive(model, doc.id, plan) {
            try importer.replace(documentId: doc.id, withFileAt: plan.source, driveRevision: "rév. 2",
                                 replacingInto: plan.newDocumentId)
        }
    }

    /// `body` pendant qu'un vrai `withDriveReplacement` sans plan ni contexte (aucune racine) tient `documentId`,
    /// garé dans son attente ; il finit ensuite normalement.
    func effectHolding(_ model: AppModel, _ documentId: String, _ body: () async throws -> Void) async throws {
        let held = EffectLatch(), release = EffectLatch()
        model.onDrain = { model.onDrain = nil; held.open(); await release.wait() }
        let holder = Task { @MainActor in _ = try? await PageShift.withDriveReplacement(model, documentId: documentId) { 1 } }
        await held.wait()
        do { try await body() } catch { release.open(); await holder.value; throw error }
        release.open()
        await holder.value
    }

    func effectNewCourse(_ model: AppModel, _ root: URL) throws {
        let importer = DocumentImporter(storage: model.storage, database: model.database)
        let source = root.appendingPathComponent("drive.pdf")
        if Self.effectsDriveWithContext, let probe = self as? EffectsHeadProbe {
            try probe.newCourseWithContext(importer, source)
        } else {
            _ = try importer.importFile(at: source, driveFileId: "fichier-drive", driveRevision: "1")
        }
    }

    /// Écritures SQL synchrones (appelables depuis un point de contrôle).
    func effectRename(_ model: AppModel, _ from: String, _ to: String) throws {
        try model.database.writer.write { try $0.execute(sql: "ALTER TABLE \(from) RENAME TO \(to)") }
    }
    func effectSetPageCount(_ model: AppModel, _ id: String, _ count: Int) throws {
        try model.database.writer.write {
            try $0.execute(sql: "UPDATE document SET pageCount = ? WHERE id = ?", arguments: [count, id])
        }
    }
    /// Une carte de plus dans l'archive : le plan de restauration relu reste valide mais change.
    func effectExtraCard(_ model: AppModel, _ archive: String) throws {
        try model.database.writer.write { db in
            guard let pageId = try String.fetchOne(db, sql: "SELECT pageId FROM pageEditRow WHERE editId = ? LIMIT 1",
                                                   arguments: [archive]) else { return }
            try db.execute(sql: "INSERT INTO pageEditRow (editId, tableName, pageId, rowJSON) VALUES (?, 'card', ?, ?)",
                           arguments: [archive, pageId, Data(#"{"id":{"integer":{"_0":999}}}"#.utf8)])
        }
    }

    func driveSource(_ root: URL, pages: Int, name: String = "drive.pdf") throws {
        let (_, merged) = try replacementPlan(root, pages: pages)
        try FileManager.default.moveItem(at: merged, to: root.appendingPathComponent(name))
    }

    /// Plan Drive rebâti depuis un fichier au nom fixe (le nom tiré au hasard par `replacementPlan` ne sort pas).
    func drivePlan(_ root: URL, name: String = "drive.pdf", pages: Int = 3) throws -> PageShift.DriveReplacement {
        let source = root.appendingPathComponent(name)
        let size = Int64(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let sha = try DocumentImporter.sha256(of: source)
        EffectHashes.shared.declare("source:" + name, sha)
        return PageShift.DriveReplacement(source: source, newDocumentId: sha,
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
            "cause " + (thrown.map { Diagnostics.describe($0) } ?? "aucune"),
        ]
        if let hits { lines.append("bras_atteint \(hits)") }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("issue.txt"))
        // Lignes E3 depuis le début du scénario : anciennes lignes, puis replis typés (étape, issue, cause).
        let e3 = DiagnosticRecorder.shared.errors.map { "ligne \($0)" }
            + DiagnosticRecorder.shared.events.map { "repli \($0.step) \($0.outcome.rawValue) cause=\($0.cause.text)" }
        try Data((e3.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("e3.txt"))
        try (self as? EffectsHeadProbe)?.dumpE4(dest, thrown: thrown)
        // Empreintes nommées par le harnais : porteurs même quand le fichier n'est plus là (source retirée, document
        // réécrit sous son identifiant d'origine). Le comparateur refuse toute empreinte sans porteur.
        let declared = EffectHashes.shared.all.map { "\($0.name) \($0.sha)" }
        try Data((declared.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("empreintes.txt"))
    }

    func arm(_ arm: EffectArm, model: AppModel, target: String) throws {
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
        case .documentOpen: model.openDocumentId = target // atteinte comptée au refus reçu, pas ici
        case .backupInProgress: LibraryBackupService.inProgress = true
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

    /// Un scénario : instantané `0-avant` (après la préparation), action, puis deux reprises (lancement, « Réessayer »).
    /// Le bras agit pendant l'action, ou pendant la première reprise (`armsResume`). `bras_atteint` : déclenchements
    /// réels comptés par le bras ; une garde compte seulement si l'action a reçu un refus ; un déclencheur SQL seulement
    /// si l'erreur `essai` est revenue.
    func runEffect(_ name: String, kind: EffectKind, arm a: EffectArm) async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            EffectHashes.shared.reset()
            EffectHashes.shared.declare("document-harnais", doc.id)
            try await kind.setup(self, model, doc, root)
            DiagnosticRecorder.shared.reset()
            let scans = DocumentScan.started.count
            try dumpEffects(name, "0-avant", model: model, root: root, thrown: nil, scans: scans, hits: nil)
            let target = try kind.target(model, doc, root)
            EffectHits.shared.reset()
            func counted(_ thrown: Error?) -> Int {
                switch a {
                case .documentOpen, .backupInProgress: return thrown == nil ? 0 : 1
                case .sqlFails: return thrown.map { "\($0)".contains("essai") ? 1 : 0 } ?? 0
                default: return EffectHits.shared.count
                }
            }
            var thrown: Error?
            if !kind.armsResume { try self.arm(a, model: model, target: target) }
            do { try await kind.act(self, model, doc, root) } catch { thrown = error }
            try disarm(model: model)
            try dumpEffects(name, "1-action", model: model, root: root, thrown: thrown, scans: scans,
                            hits: kind.armsResume ? nil : counted(thrown))
            if kind.armsResume { try self.arm(a, model: model, target: target) }
            PageShift.reconcile(model)
            let resumeHits = kind.armsResume ? counted(nil) : nil
            try disarm(model: model)
            try dumpEffects(name, "2-reprise", model: model, root: root, thrown: nil, scans: scans, hits: resumeHits)
            PageShift.reconcile(model)
            try dumpEffects(name, "3-reprise", model: model, root: root, thrown: nil, scans: scans, hits: nil)
        }
    }

    /// Matrice entière ; `driveOnly` : familles Drive seulement (rejouées avec contexte par la copie L10).
    func runEffectsMatrix(prefix: String, driveOnly: Bool) async throws {
        for kind in Self.effectKinds where !driveOnly || kind.drive {
            for a in kind.arms {
                try await runEffect("\(prefix)\(kind.name)-\(a.name)", kind: kind, arm: a)
            }
        }
        for (name, scenario) in effectInterleavings {
            try await runEffect("\(prefix)entrelacement-\(name)", kind: EffectKind(name: name, arms: [.nominal], act: scenario),
                                arm: .nominal)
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
            try await runEffect("journal-ancien-\(stage)", kind: EffectKind(name: stage, setup: { t, _, _, root in
                try t.marker(root, stage: stage) }), arm: .nominal)
        }
        try await runEffect("journal-illisible", kind: EffectKind(name: "illisible", setup: { _, _, _, root in
            try Data("{".utf8).write(to: root.appendingPathComponent("page-shift.json"))
        }), arm: .nominal)
        for absent in [false, true] {
            try await runEffect("journal-remplacement\(absent ? "-pdf-absent" : "")", kind: EffectKind(name: "r", setup: { t, model, doc, root in
                try t.driveSource(root, pages: 3)
                let plan = try t.drivePlan(root)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try t.writeReplacementJournal(root, oldId: doc.id, oldCount: current.pageCount,
                                              oldSize: current.fileSize, plan: plan)
                if absent { try FileManager.default.removeItem(at: plan.source) }
            }), arm: .nominal)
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

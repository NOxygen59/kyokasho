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
/// l'essai est ignoré (rien n'est écrit).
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

    enum EffectArm {
        case nominal, checkpoint(String), cancel(String), fault(String, Int), offActorFault(Int)
        case documentOpen, backupInProgress

        var name: String {
            switch self {
            case .nominal: "nominal"
            case .checkpoint(let p): "coupure@\(p)"
            case .cancel(let p): "annulation@\(p)"
            case .fault(let s, let c): "panne\(c)@\(s)"
            case .offActorFault(let c): "panne\(c)@corrections.decodage-hors-fil"
            case .documentOpen: "garde-document-ouvert"
            case .backupInProgress: "garde-sauvegarde"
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
    }

    /// Opération jouée : préparation hors bras (aucune panne), puis action sous le bras.
    struct EffectKind {
        let name: String
        let setup: (PageShiftRecoveryTests, AppModel, LibraryDocument, URL) async throws -> Void
        let act: (PageShiftRecoveryTests, AppModel, LibraryDocument, URL) async throws -> Void
    }

    static var effectKinds: [EffectKind] {
        [
            EffectKind(name: "retrait", setup: { _, _, _, _ in }, act: { _, model, doc, _ in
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
            EffectKind(name: "drive", setup: { t, _, _, root in
                let (_, merged) = try t.replacementPlan(root, pages: 3)
                try FileManager.default.moveItem(at: merged, to: root.appendingPathComponent("drive.pdf"))
            }, act: { t, model, doc, root in
                let plan = try t.drivePlan(root)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                    try importer.replace(documentId: doc.id, withFileAt: plan.source, driveRevision: "rév. 2",
                                         replacingInto: plan.newDocumentId)
                }
            }),
        ]
    }

    /// Plan Drive rebâti depuis un fichier au nom fixe (le nom tiré au hasard par `replacementPlan` ne sort pas).
    func drivePlan(_ root: URL) throws -> PageShift.DriveReplacement {
        let source = root.appendingPathComponent("drive.pdf")
        let size = Int64(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        return PageShift.DriveReplacement(source: source, newDocumentId: try DocumentImporter.sha256(of: source),
                                          pageCount: 3, fileSize: size, driveRevision: "rév. 2")
    }

    func dumpEffects(_ name: String, _ phase: String, model: AppModel, root: URL, thrown: Error?, scans: Int) throws {
        guard let out = ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] else { return }
        let dest = URL(fileURLWithPath: out).appendingPathComponent(name).appendingPathComponent(phase)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: root, to: dest.appendingPathComponent("racine"))
        let lines = [
            "erreur " + (thrown.map { "\(String(reflecting: type(of: $0))) \($0)" } ?? "aucune"),
            "message " + (model.storageRecoveryError ?? "aucun"),
            "analyses_lancees \(DocumentScan.started.count - scans)",
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("issue.txt"))
    }

    func arm(_ arm: EffectArm, model: AppModel, doc: LibraryDocument) {
        switch arm {
        case .nominal: break
        case .checkpoint(let point): PageShift.checkpoint = { if $0 == point { throw PowerLoss.simulated } }
        case .cancel(let point): PageShift.checkpoint = { if $0 == point { throw CancellationError() } }
        case .fault(let site, let code):
            PageShift.fault = { if $0 == site { throw NSError(domain: NSCocoaErrorDomain, code: code) } }
        case .offActorFault(let code):
            PageShift.offActorFault.set { _ in throw NSError(domain: NSCocoaErrorDomain, code: code) }
        case .documentOpen: model.openDocumentId = doc.id
        case .backupInProgress: LibraryBackupService.inProgress = true
        }
    }

    func disarm(model: AppModel) {
        PageShift.checkpoint = nil
        PageShift.fault = nil
        PageShift.offActorFault.set(nil)
        model.openDocumentId = nil
        LibraryBackupService.inProgress = false
    }

    /// Un scénario : action sous le bras, puis deux reprises (lancement puis « Réessayer »), un instantané après chacune.
    func runEffect(_ name: String, setup: @escaping (AppModel, LibraryDocument, URL) async throws -> Void,
                   act: @escaping (AppModel, LibraryDocument, URL) async throws -> Void,
                   arming: @escaping (AppModel, LibraryDocument) -> Void) async throws {
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            try await setup(model, doc, root)
            let scans = DocumentScan.started.count
            arming(model, doc)
            var thrown: Error?
            do { try await act(model, doc, root) } catch { thrown = error }
            disarm(model: model)
            try dumpEffects(name, "1-action", model: model, root: root, thrown: thrown, scans: scans)
            PageShift.reconcile(model)
            try dumpEffects(name, "2-reprise", model: model, root: root, thrown: nil, scans: scans)
            PageShift.reconcile(model)
            try dumpEffects(name, "3-reprise", model: model, root: root, thrown: nil, scans: scans)
        }
    }

    func testEffetsComparesALaBase() async throws {
        guard ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] != nil else {
            throw XCTSkip("comparaison à la base : lancée par scripts/comparer_effets_pageshift.py")
        }
        for kind in Self.effectKinds {
            for a in EffectArm.all {
                try await runEffect("\(kind.name)-\(a.name)", setup: { try await kind.setup(self, $0, $1, $2) },
                                    act: { try await kind.act(self, $0, $1, $2) },
                                    arming: { self.arm(a, model: $0, doc: $1) })
            }
        }
        // Reprises seules, depuis un journal posé à la main.
        for stage in ["cards", "report", "files"] {
            try await runEffect("journal-ancien-\(stage)", setup: { _, _, root in try self.marker(root, stage: stage) },
                                act: { _, _, _ in }, arming: { _, _ in })
        }
        try await runEffect("journal-illisible", setup: { _, _, root in
            try Data("{".utf8).write(to: root.appendingPathComponent("page-shift.json"))
        }, act: { _, _, _ in }, arming: { _, _ in })
        for absent in [false, true] {
            try await runEffect("journal-remplacement\(absent ? "-pdf-absent" : "")", setup: { model, doc, root in
                let (_, merged) = try self.replacementPlan(root, pages: 3)
                try FileManager.default.moveItem(at: merged, to: root.appendingPathComponent("drive.pdf"))
                let plan = try self.drivePlan(root)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try self.writeReplacementJournal(root, oldId: doc.id, oldCount: current.pageCount,
                                                 oldSize: current.fileSize, plan: plan)
                if absent { try FileManager.default.removeItem(at: plan.source) }
            }, act: { _, _, _ in }, arming: { _, _ in })
        }
    }
}

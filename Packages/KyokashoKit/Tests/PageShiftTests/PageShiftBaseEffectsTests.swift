// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import OCRKit
import PDFKit
@testable import ReaderCore
import ReviewKit
import XCTest

/// E4 lot L10 (`E4-L10-CONTRAT.md` r8 § 6 bis, P1) : effets comparés à la base fixe `ea5c8fe`. Ce fichier et
/// `Adapters.swift` n'emploient que l'API de la base : `scripts/comparer_effets_pageshift.py` les superpose à une copie
/// de travail de `ea5c8fe`, les joue des deux côtés et compare les instantanés normalisés. Sans `KYOKASHO_EFFETS_DIR`,
/// l'essai est ignoré (rien n'est écrit). Ce qui n'existe qu'ici (contexte Drive) passe par `EffectsHeadProbe`, que
/// seule la copie de travail L10 fournit. r8 : **aucune lecture E4** ; montages, résultats par appel, flux E3 ordonné,
/// mode, identifiant ouvert, relances et temporaires sont écrits pour le comparateur (P1.1 à P1.10).
@MainActor protocol EffectsHeadProbe: AnyObject {
    /// Même conclusion que `importFromDrive` : vrai `withDriveReplacement` **avec** contexte, puis racine `drive_import`.
    func driveWithContext<T>(_ model: AppModel, documentId: String, replacement: PageShift.DriveReplacement?,
                             operation: @escaping () async throws -> T) async throws -> T
    /// Cours neuf ou déjà présent, comme `importFromDrive` sans cours existant : E avant `perform`, vrai importeur.
    func newCourseWithContext(_ importer: DocumentImporter, _ source: URL) throws
}

/// Bras réellement atteints, par crochet (total = `bras_atteint`) : compteur partagé avec la panne hors du fil principal.
final class EffectHits: @unchecked Sendable {
    static let shared = EffectHits()
    private let lock = NSLock()
    private var byHook: [(String, Int)] = []
    func hit(_ hook: String) {
        lock.withLock {
            if let i = byHook.firstIndex(where: { $0.0 == hook }) { byHook[i].1 += 1 } else { byHook.append((hook, 1)) }
        }
    }
    func reset() { lock.withLock { byHook = [] } }
    var count: Int { lock.withLock { byHook.reduce(0) { $0 + $1.1 } } }
    var hooks: [(String, Int)] { lock.withLock { byHook } }
}

/// Montages d'une phase (annexe, colonne « Montages exigés ») : `montage <rôle>:<nom> <n>`, crédité **après** la
/// manipulation réussie. `open` constate un `0` (compteur ouvert avant le chemin, écrit en fin de phase).
final class EffectMontages: @unchecked Sendable {
    static let shared = EffectMontages()
    private let lock = NSLock()
    private var values: [(String, Int)] = []
    private func key(_ name: String, _ role: String) -> String { "\(role):\(name)" }
    func open(_ name: String, role: String = "-") {
        lock.withLock { if !values.contains(where: { $0.0 == key(name, role) }) { values.append((key(name, role), 0)) } }
    }
    func note(_ name: String, role: String = "-", _ n: Int = 1) {
        lock.withLock {
            if let i = values.firstIndex(where: { $0.0 == key(name, role) }) { values[i].1 += n } else { values.append((key(name, role), n)) }
        }
    }
    func take() -> [String] { lock.withLock { defer { values = [] }; return values.map { "montage \($0.0) \($0.1)" } } }
}

/// Lignes d'en-tête d'une phase (mode par rôle, résultat par appel, attendus calculés dans l'essai).
@MainActor final class EffectNotes {
    static let shared = EffectNotes()
    private var lines: [String] = []
    func add(_ line: String) { lines.append(line) }
    func take() -> [String] { defer { lines = [] }; return lines }
    func peek() -> [String] { lines }
}

/// Empreintes et identifiants déclarés par nom pendant un scénario (document du harnais, document B, sources Drive).
final class EffectHashes: @unchecked Sendable {
    static let shared = EffectHashes()
    private let lock = NSLock()
    private var stored: [(name: String, sha: String)] = []
    func declare(_ name: String, _ sha: String) {
        lock.withLock { if !stored.contains(where: { $0 == (name, sha) }) { stored.append((name, sha)) } }
    }
    func reset() { lock.withLock { stored = [] } }
    var all: [(name: String, sha: String)] { lock.withLock { stored } }
    /// Nom déclaré d'un identifiant de document, sinon l'identifiant lui-même (normalisé par le comparateur).
    func name(ofId id: String) -> String { all.first { $0.sha == id }?.name ?? id }
    /// Rôle d'une référence salée E3 : nom déclaré dont la référence est celle-ci (P1.6, sel fixe du centre).
    func name(ofRef ref: String) -> String {
        all.first { DiagnosticCenter.shared.ref($0.sha).text == ref }?.name ?? "inconnue"
    }
}

@MainActor final class EffectLatch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func open() { isOpen = true; waiters.forEach { $0.resume() }; waiters = [] }
    func wait() async { if isOpen { return }; await withCheckedContinuation { waiters.append($0) } }
}

/// Cause brute de l'erreur reçue (`domaine#code`, rendu du harnais), distincte du texte E3 (P1.10, annexe).
func effectRawCause(_ error: Error) -> String { "\((error as NSError).domain)#\((error as NSError).code)" }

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
    /// Crochet de phase de reprise (`2` ou `3`).
    typealias EffectPhaseStep = (PageShiftRecoveryTests, AppModel, LibraryDocument, URL, Int) async throws -> Void

    struct EffectKind {
        let name: String
        var drive = false
        /// Rejoué avec contexte (`contexte-…`) par la copie L10 ; faux pour une clé volontairement sans contexte.
        var withContext = true
        /// Clé sans suffixe de bras (scénarios NOUVEAUX de l'annexe B) : aucun total `bras_atteint`, seulement les
        /// compteurs par crochet (`bras_crochet`), jamais additionnés.
        var bare = false
        /// Aucun compteur de bras (annexe `- - - -`) bien que la clé porte le suffixe `-nominal`.
        var uncounted = false
        var arms: [EffectArm] = EffectArm.all
        /// Document visé par l'action (garde « document ouvert » posée sur lui, pas sur le document du harnais).
        var target: (AppModel, LibraryDocument, URL) throws -> String = { _, doc, _ in doc.id }
        /// Bras armé pendant la **première reprise** au lieu de l'action (journal laissé par `setup`).
        var armsResume = false
        var setup: EffectStep = { _, _, _, _ in }
        var act: EffectStep = { _, _, _, _ in }
        /// Après le relevé de l'identifiant ouvert, avant l'instantané `1-action` (remise en état observable).
        var afterAct: EffectStep = { _, _, _, _ in }
        /// Avant chaque `reconcile` de reprise, et juste après (avant `disarm` et l'instantané).
        var beforeResume: EffectPhaseStep = { _, _, _, _, _ in }
        var afterResume: EffectPhaseStep = { _, _, _, _, _ in }
    }

    /// Appel Drive du scénario : sans contexte, ou avec contexte si le mode le demande. Mode attesté par rôle (P1.1) ;
    /// en mode `contexte`, l'absence de l'adaptateur de tête est **fatale**, jamais un repli sans contexte.
    func effectDrive<T>(_ model: AppModel, _ documentId: String, _ plan: PageShift.DriveReplacement?, role: String = "-",
                        _ operation: @escaping () async throws -> T) async throws -> T {
        if Self.effectsDriveWithContext {
            guard let probe = self as? EffectsHeadProbe else { fatalError("mode contexte sans EffectsHeadProbe") }
            EffectNotes.shared.add("mode \(role) contexte")
            return try await probe.driveWithContext(model, documentId: documentId, replacement: plan, operation: operation)
        }
        EffectNotes.shared.add("mode \(role) sans")
        return try await PageShift.withDriveReplacement(model, documentId: documentId, replacement: plan, operation: operation)
    }

    /// Résultat **au point de réception** d'un appel désigné (P1.10), jamais avalé sans trace.
    func effectOutcome<T>(_ role: String, _ body: () async throws -> T) async -> T? {
        do {
            let value = try await EffectCall.$role.withValue(role) { try await body() }
            EffectNotes.shared.add("resultat \(role) retour \(type(of: value))(\(value))")
            return value
        } catch {
            EffectNotes.shared.add("resultat \(role) erreur \(String(reflecting: type(of: error))) "
                                   + "texte=\(type(of: error) is NSError.Type ? error.localizedDescription : "\(error)") "
                                   + "cause=\(effectRawCause(error))")
            return nil
        }
    }

    static var effectKinds: [EffectKind] {
        let montages = EffectMontages.shared
        return [
            EffectKind(name: "retrait", act: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration", setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) },
                       act: { t, model, doc, _ in
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: try t.archiveId(model, doc))
            }),
            EffectKind(name: "ajout", setup: { t, _, _, root in try t.effectInput(root) }, act: { _, model, doc, root in
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: 4)
            }),
            EffectKind(name: "drive", drive: true, setup: { t, _, _, root in try t.driveSource(root, pages: 3) },
                       act: { t, model, doc, root in try await t.effectReplace(model, doc, root) }),
            // PDF de la nouvelle version absent au moment de `complete` : vraie garde PDF par l'appel direct.
            EffectKind(name: "drive-pdf-absent", drive: true, setup: { t, _, _, root in try t.driveSource(root, pages: 3) },
                       act: { t, model, doc, root in
                let plan = try t.drivePlan(root)
                montages.open("source_retiree_dans_operation")
                _ = try await t.effectDrive(model, doc.id, plan) {
                    try FileManager.default.removeItem(at: plan.source)
                    montages.note("source_retiree_dans_operation")
                }
            }),
            // Même PDF (empreinte = identifiant) : vrai `replace` sans plan dans `withDriveReplacement`.
            EffectKind(name: "drive-identique", drive: true, arms: EffectArm.all + [.sqlFails("UPDATE")],
                       target: { _, _, root in try DocumentImporter.sha256(of: root.appendingPathComponent("drive.pdf")) },
                       setup: { t, model, _, root in
                try t.driveSource(root, pages: 3)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                _ = try importer.importFile(at: root.appendingPathComponent("drive.pdf"), driveFileId: "fichier-drive",
                                            driveRevision: "1")
                montages.note("import_prealable")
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
                montages.note("import_prealable")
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
                    montages.note("marqueur.tronque_accolade")
                }
            }),
            EffectKind(name: "drive-journal-disparu", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let plan = try t.drivePlan(root), marker = t.markerURL
                _ = try await t.effectDrive(model, doc.id, plan) {
                    try FileManager.default.removeItem(at: marker)
                    montages.note("marqueur.retire")
                }
            }),
            EffectKind(name: "drive-journal-remplace", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let plan = try t.drivePlan(root), marker = t.markerURL
                _ = try await t.effectDrive(model, doc.id, plan) {
                    try Data("{".utf8).write(to: marker, options: .atomic)
                    montages.note("marqueur.remplace_atomique")
                }
            }),
            // Gardes de données aux sites obligatoires : lecture qui aboutit à faux, lecture qui lève.
            EffectKind(name: "retrait-garde-finale-fausse", arms: [.nominal], act: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "build.after" {
                    try t.effectSetPageCount(model, doc.id, 7); montages.note("build.after:nombre_pages_7") } }
                defer { PageShift.checkpoint = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "retrait-lecture-finale-levee", arms: [.nominal], act: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "build.after" {
                    try t.effectRename(model, "document", "documentCache"); montages.note("build.after:table_document_renommee") } }
                defer {
                    PageShift.checkpoint = nil
                    if (try? t.effectRename(model, "documentCache", "document")) != nil { montages.note("table_document_retablie") }
                }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration-plan-different", arms: [.nominal],
                       setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) }, act: { t, model, doc, _ in
                let archive = try t.archiveId(model, doc)
                PageShift.checkpoint = { if $0 == "build.after", try t.effectExtraCard(model, archive) {
                    montages.note("build.after:carte_ajoutee_inseree") } }
                defer { PageShift.checkpoint = nil }
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            EffectKind(name: "restauration-lecture-plan-levee", arms: [.nominal],
                       setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) }, act: { t, model, doc, _ in
                let archive = try t.archiveId(model, doc)
                PageShift.checkpoint = { if $0 == "build.after" {
                    try t.effectRename(model, "pageEdit", "pageEditCache"); montages.note("build.after:table_pageEdit_renommee") } }
                defer {
                    PageShift.checkpoint = nil
                    if (try? t.effectRename(model, "pageEditCache", "pageEdit")) != nil { montages.note("table_pageEdit_retablie") }
                }
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            // Annulation réelle de la tâche avant tout effet (site admissible) ; gardes différées du retrait.
            EffectKind(name: "retrait-tache-annulee", arms: [.nominal], act: { _, model, doc, _ in
                let task = Task { @MainActor in try await PageShift.removePages(model, document: doc, pages: [0]) }
                task.cancel()
                montages.note("tache_annulee_avant_execution")
                try await task.value
            }),
            EffectKind(name: "retrait-garde-lecture-ia", arms: [.nominal], act: { _, model, doc, _ in
                model.onDrain = {
                    AITaskCenter.shared.jobs = [.init(key: "scan|\(doc.id)")]
                    montages.note("ia_posee_dans_attente")
                }
                defer { AITaskCenter.shared.jobs = []; model.onDrain = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "retrait-garde-occupe-apres-preparation", arms: [.nominal], act: { _, model, doc, _ in
                PageShift.checkpoint = { if $0 == "build.after" {
                    model.openDocumentId = doc.id; montages.note("build.after:document_ouvert") } }
                defer { PageShift.checkpoint = nil; model.openDocumentId = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            // Gardes de la table § 3 : opération en cours (document tenu par un vrai appel suspendu, ou journal
            // présent), reprise en attente avant et après préparation, IA après l'attente Drive, bases indisponibles,
            // insertion incohérente, copie de restauration absente ou altérée.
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
                montages.note("marqueur_pose")
            }, act: { t, model, doc, root in
                montages.note("marqueur_present_a_l_appel", FileManager.default.fileExists(atPath: t.markerURL.path) ? 1 : 0)
                // `blocksAI` compte aussi le marqueur (`pendingDocumentId`) ; `applyingDocuments` est privé à la base :
                // le marqueur est mis de côté le temps de la seule lecture, puis remis tel quel.
                let aside = t.markerURL.appendingPathExtension("lecture")
                try FileManager.default.moveItem(at: t.markerURL, to: aside)
                let reserved = PageShift.blocksAI(jobKey: "scan|\(doc.id)")
                try FileManager.default.moveItem(at: aside, to: t.markerURL)
                montages.note("aucune_reservation_a_l_appel", reserved ? 0 : 1)
                try await t.effectReplace(model, doc, root)
            }),
            EffectKind(name: "drive-garde-lecture-ia", drive: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                model.onDrain = {
                    AITaskCenter.shared.jobs = [.init(key: "scan|\(doc.id)")]
                    montages.note("ia_posee_dans_attente")
                }
                defer { AITaskCenter.shared.jobs = []; model.onDrain = nil }
                try await t.effectReplace(model, doc, root)
            }),
            EffectKind(name: "retrait-reprise-en-attente", arms: [.nominal], setup: { t, _, _, root in
                try t.marker(root, stage: "cards")
                montages.note("marqueur_pose")
            }, act: { _, model, doc, _ in try await PageShift.removePages(model, document: doc, pages: [0]) }),
            EffectKind(name: "retrait-occupe-journal-apres-preparation", arms: [.nominal], act: { t, model, doc, root in
                PageShift.checkpoint = { if $0 == "build.after" {
                    try t.marker(root, stage: "cards"); montages.note("build.after:marqueur_pose") } }
                defer { PageShift.checkpoint = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "ajout-bases-indisponibles", arms: [.nominal], setup: { t, _, _, root in try t.effectInput(root) },
                       act: { _, model, doc, root in
                model.persistentStorageAvailable = false
                montages.note("bases_coupees")
                defer { model.persistentStorageAvailable = true }
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: 4)
            }),
            EffectKind(name: "retrait-bases-indisponibles", arms: [.nominal], act: { _, model, doc, _ in
                model.persistentStorageAvailable = false
                montages.note("bases_coupees")
                defer { model.persistentStorageAvailable = true }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration-bases-indisponibles", arms: [.nominal],
                       setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) }, act: { t, model, doc, _ in
                let archive = try t.archiveId(model, doc)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                model.persistentStorageAvailable = false
                montages.note("bases_coupees")
                defer { model.persistentStorageAvailable = true }
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            EffectKind(name: "ajout-insertion-incoherente", arms: [.nominal], setup: { t, _, _, root in try t.effectInput(root) },
                       act: { _, model, doc, root in
                montages.note("newCount_egal_ancien")
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: doc.pageCount)
            }),
            EffectKind(name: "restauration-copie-absente", arms: [.nominal],
                       setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) }, act: { t, model, doc, root in
                let archive = try t.archiveId(model, doc)
                try FileManager.default.removeItem(at: root.appendingPathComponent("PageShift/\(archive)/original.pdf"))
                montages.note("original_retire")
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            EffectKind(name: "restauration-copie-alteree", arms: [.nominal],
                       setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) }, act: { t, model, doc, root in
                let archive = try t.archiveId(model, doc)
                let original = root.appendingPathComponent("PageShift/\(archive)/original.pdf")
                try (try Data(contentsOf: original) + Data("altéré".utf8)).write(to: original)
                montages.note("original_altere")
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: archive)
            }),
            // Reprises : journal v2 ; bases indisponibles ; PDF Drive absent dont le retrait du journal échoue.
            EffectKind(name: "journal-v2", arms: [.nominal], setup: { t, model, doc, root in
                try await t.interruptedApply(model, doc, root, at: "journal.after")
                if t.journalExists(root) { montages.note("coupure.journal.after") }
                var p = try t.journal(root)
                p.version = 2
                p.cardPages = p.cardTargets?.compactMapValues { $0 }
                p.cardTargets = nil
                p.mapping = nil
                p.expectedLayoutVersion = nil
                try t.writeJournal(p, root)
                montages.note("conversion_v2")
            }),
            EffectKind(name: "reprise-bases-indisponibles", arms: [.nominal], setup: { t, _, _, root in
                try t.marker(root, stage: "cards")
                montages.note("marqueur_pose")
            }, act: { _, model, _, _ in
                model.persistentStorageAvailable = false
                montages.note("bases_coupees")
                defer { model.persistentStorageAvailable = true }
                PageShift.reconcile(model)
                montages.note("reconcile")
            }),
            EffectKind(name: "journal-remplacement-pdf-absent-retrait", arms: [.nominal, .fault("reprise.retrait_journal", 513)],
                       armsResume: true, setup: { t, model, doc, root in try t.effectSuspendedReplacement(model, doc, root) }),
            // Reprises sous chaque bras : journal laissé par une coupure (retrait, puis remplacement Drive).
            EffectKind(name: "reprise-retrait", armsResume: true, setup: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "database.after" { montages.note("coupure.database.after"); throw PowerLoss.simulated } }
                defer { PageShift.checkpoint = nil }
                _ = try? await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "reprise-drive", armsResume: true, setup: { t, model, doc, root in
                try t.driveSource(root, pages: 3)
                let plan = try t.drivePlan(root)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                PageShift.checkpoint = { if $0 == "cards.after" { montages.note("coupure.cards.after"); throw PowerLoss.simulated } }
                defer { PageShift.checkpoint = nil }
                _ = try? await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan) {
                    try importer.replace(documentId: doc.id, withFileAt: plan.source, driveRevision: "rév. 2",
                                         replacingInto: plan.newDocumentId)
                }
            }),
            // Reprise : synchronisation qui lève après retrait du journal ; ancien journal dont la lecture SQL lève.
            EffectKind(name: "reprise-synchronisation-levee", arms: [.nominal], setup: { t, model, doc, _ in
                PageShift.checkpoint = { if $0 == "database.after" { montages.note("coupure.database.after"); throw PowerLoss.simulated } }
                defer { PageShift.checkpoint = nil }
                _ = try? await PageShift.removePages(model, document: doc, pages: [0])
            }, act: { t, model, _, _ in
                PageShift.checkpoint = { if $0 == "complete.before" {
                    try t.effectRename(model, "pageEdit", "pageEditCache"); montages.note("complete.before:table_pageEdit_renommee") } }
                PageShift.reconcile(model)
                montages.note("reconcile")
                PageShift.checkpoint = nil
                try t.effectRename(model, "pageEditCache", "pageEdit")
                montages.note("table_pageEdit_retablie")
            }),
            EffectKind(name: "reprise-ancien-journal-lecture-levee", arms: [.nominal], setup: { t, model, doc, root in
                try t.effectOldJournal(model, doc, oldCount: 1, newCount: 2, pdfPages: 1)
                montages.note("pdf_1_page")
            }, act: { t, model, _, _ in
                try t.effectRename(model, "document", "documentCache")
                montages.note("table_document_renommee")
                PageShift.reconcile(model)
                montages.note("reconcile")
                try t.effectRename(model, "documentCache", "document")
                montages.note("table_document_retablie")
            }),
        ] + newKinds
    }

    // MARK: Scénarios NOUVEAUX (annexe B), clés exactes

    static var newKinds: [EffectKind] {
        let montages = EffectMontages.shared
        let rereadDrive = { (t: PageShiftRecoveryTests, model: AppModel, root: URL, name: String) throws in
            let id = try DocumentImporter.sha256(of: root.appendingPathComponent("drive.pdf"))
            let stored = try model.database.document(id: id)
            if stored?.driveFileId == "fichier-drive", stored?.driveRevision == "rév. 7" { montages.note(name) }
        }
        return [
            EffectKind(name: "drive-ouvert-et-ia-apres-attente", drive: true, bare: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                model.onDrain = {
                    model.openDocumentId = doc.id
                    montages.note("document_ouvert_pose_dans_attente")
                    AITaskCenter.shared.jobs = [.init(key: "scan|\(doc.id)")]
                    montages.note("ia_posee_dans_attente")
                }
                defer { AITaskCenter.shared.jobs = []; model.onDrain = nil }
                try await t.effectReplace(model, doc, root)
            }),
            EffectKind(name: "drive-journal-after-retrait-refuse", drive: true, bare: true, arms: [.nominal],
                       setup: { t, model, doc, root in
                try t.driveSource(root, pages: 3)
                if let json = try model.database.ocrResult(documentId: doc.id, pageIndex: 0, engine: "test")?.json,
                   (try? JSONDecoder().decode(OCRPage.self, from: json)) == nil { montages.note("ocr_seed_illisible") }
            }, act: { t, model, doc, root in
                let hits = EffectHits.shared
                PageShift.checkpoint = { if $0 == "journal.after" { hits.hit("journal.after"); throw PowerLoss.simulated } }
                PageShift.fault = { if $0 == "remplacement.retrait_journal" {
                    hits.hit("remplacement.retrait_journal"); throw NSError(domain: NSCocoaErrorDomain, code: 513) } }
                defer { PageShift.checkpoint = nil; PageShift.fault = nil }
                do { try await t.effectReplace(model, doc, root) } catch {
                    if FileManager.default.fileExists(atPath: root.appendingPathComponent("drive.pdf").path) {
                        montages.note("source_pdf_presente_fin_action")
                    }
                    if let kept = try model.database.document(id: doc.id), kept.pageCount == doc.pageCount {
                        montages.note("ancien_document_intact_fin_action")
                    }
                    throw error
                }
            }, beforeResume: { _, _, _, _, phase in
                if phase == 2, PageShift.checkpoint == nil, PageShift.fault == nil { montages.note("crochets_desarmes") }
            }),
            EffectKind(name: "drive-retrait-deja-absent", drive: true, bare: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let hits = EffectHits.shared, marker = t.markerURL
                PageShift.checkpoint = { if $0 == "journal.after" { hits.hit("journal.after"); throw PowerLoss.simulated } }
                PageShift.fault = { if $0 == "remplacement.retrait_journal" {
                    hits.hit("remplacement.retrait_journal")
                    try FileManager.default.removeItem(at: marker)
                    montages.note("marqueur_retire_dans_crochet")
                } }
                defer { PageShift.checkpoint = nil; PageShift.fault = nil }
                try await t.effectReplace(model, doc, root)
            }),
            EffectKind(name: "reprise-retrait-deja-absent", bare: true, arms: [.nominal],
                       setup: { t, model, doc, root in try t.effectSuspendedReplacement(model, doc, root) },
                       beforeResume: { t, _, _, _, phase in
                guard phase == 2 else { return }
                let hits = EffectHits.shared, marker = t.markerURL
                PageShift.fault = { if $0 == "reprise.retrait_journal" {
                    hits.hit("reprise.retrait_journal")
                    try FileManager.default.removeItem(at: marker)
                    montages.note("marqueur_retire_dans_crochet")
                } }
            }),
            EffectKind(name: "ajout-brouillons-indecodables", bare: true, arms: [.nominal], setup: { t, _, doc, root in
                try t.effectInput(root)
                try t.effectUnreadableDrafts(doc)
            }, act: { _, model, doc, root in
                _ = try await PageShift.apply(model, document: doc, merged: root.appendingPathComponent("input.pdf"),
                                              offset: 2, newCount: 4)
            }),
            EffectKind(name: "retrait-brouillons-indecodables", bare: true, arms: [.nominal],
                       setup: { t, _, doc, _ in try t.effectUnreadableDrafts(doc) }, act: { _, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration-brouillons-indecodables", bare: true, arms: [.nominal], setup: { t, model, doc, _ in
                try await t.effectRemovedFirst(model, doc)
                try t.effectUnreadableDrafts(doc)
            }, act: { t, model, doc, _ in
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try await PageShift.restorePages(model, document: current, archiveId: try t.archiveId(model, doc))
            }),
            EffectKind(name: "retrait-preparation-pdf-echoue", bare: true, arms: [.nominal], act: { t, model, doc, _ in
                try t.effectCurrentPDFWithOtherCount(model, doc)
                montages.open("passage:build.after")
                PageShift.checkpoint = { if $0 == "build.after" { montages.note("passage:build.after") } }
                defer { PageShift.checkpoint = nil }
                try await PageShift.removePages(model, document: doc, pages: [0])
            }),
            EffectKind(name: "restauration-preparation-pdf-echoue", bare: true, arms: [.nominal],
                       setup: { t, model, doc, _ in try await t.effectRemovedFirst(model, doc) }, act: { t, model, doc, _ in
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try t.effectCurrentPDFWithOtherCount(model, current)
                montages.open("passage:build.after")
                PageShift.checkpoint = { if $0 == "build.after" { montages.note("passage:build.after") } }
                defer { PageShift.checkpoint = nil }
                try await PageShift.restorePages(model, document: current, archiveId: try t.archiveId(model, doc))
            }),
            // Ancien journal v1 au stade `db` : retour arrière appliqué (`ancien_annule`), ou rien à défaire.
            EffectKind(name: "journal-ancien-annule", uncounted: true, arms: [.nominal], setup: { t, model, doc, _ in
                try t.effectOldJournal(model, doc, oldCount: 1, newCount: 2, pdfPages: 1)
                if PDFDocument(url: model.storage.url(for: doc.id))?.pageCount == 1,
                   try model.database.document(id: doc.id)?.pageCount == 2 { montages.note("pdf_a_defaire") }
            }),
            EffectKind(name: "journal-ancien-rien", uncounted: true, arms: [.nominal], setup: { t, model, doc, _ in
                try t.effectOldJournal(model, doc, oldCount: 2, newCount: 3, pdfPages: 2)
                if PDFDocument(url: model.storage.url(for: doc.id))?.pageCount == 2,
                   try model.database.document(id: doc.id)?.pageCount == 2 { montages.note("rien_a_defaire") }
            }),
            EffectKind(name: "reprise-repetee-refus", bare: true, arms: [.nominal], setup: { t, _, _, root in
                try t.marker(root, stage: "cards")
                montages.note("marqueur_pose")
            }, beforeResume: { _, model, _, _, _ in
                model.persistentStorageAvailable = false
                montages.note("bases_coupees")
            }, afterResume: { _, model, _, _, _ in model.persistentStorageAvailable = true }),
            EffectKind(name: "reprise-sans-journal-synchro-levee", bare: true, arms: [.nominal], setup: { t, model, doc, _ in
                try await PageShift.removePages(model, document: doc, pages: [0])
                if (try? t.archiveId(model, doc)) != nil { montages.note("copie_reelle") }
            }, act: { t, model, doc, _ in
                model.openDocumentId = doc.id
                montages.note("document_ouvert_avant")
                try t.effectRename(model, "pageEdit", "pageEditCache")
                montages.note("pageEdit_leve_avant_reconcile")
                PageShift.reconcile(model)
                montages.note("reconcile")
            }, afterAct: { t, model, _, _ in
                try t.effectRename(model, "pageEditCache", "pageEdit")
                montages.note("table_pageEdit_retablie")
            }),
            // Branche directe de l'app : aucun cours n'a ce `driveFileId`, PDF connu par empreinte et non lié.
            EffectKind(name: "drive-apres-revision", drive: true, withContext: false, bare: true, arms: [.nominal],
                       setup: { t, model, _, root in
                try t.driveSource(root, pages: 3)
                let source = root.appendingPathComponent("drive.pdf")
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                let known = try importer.importFile(at: source)
                if known.document.driveFileId == nil { montages.note("pdf_deja_connu_non_lie") }
            }, act: { t, model, _, root in
                let source = root.appendingPathComponent("drive.pdf")
                if try model.database.allDocuments().allSatisfy({ $0.driveFileId != "fichier-drive" }) {
                    montages.note("aucun_cours_drive_trouve")
                }
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                EffectNotes.shared.add("mode - sans")
                do {
                    _ = try importer.importFile(at: source, driveFileId: "fichier-drive", driveRevision: "rév. 7")
                    montages.note("importFile_direct_appele")
                    montages.note("panne_PowerLoss_apres_retour_importFile")
                    throw PowerLoss.simulated
                } catch {
                    try rereadDrive(t, model, root, "driveFileId_et_revision_relus_apres_erreur")
                    throw error
                }
            }, afterResume: { t, model, _, root, _ in try rereadDrive(t, model, root, "driveFileId_et_revision_relus") }),
            EffectKind(name: "drive-plan-echoue", drive: true, withContext: false, bare: true, arms: [.nominal],
                       setup: { _, _, doc, root in
                let source = root.appendingPathComponent("drive.pdf")
                try Data("pas un PDF : octets lisibles".utf8).write(to: source)
                if try DocumentImporter.sha256(of: source) != doc.id { montages.note("source_drive_lisible_non_pdf") }
            }, act: { _, model, doc, root in
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                EffectNotes.shared.add("mode - sans")
                montages.note("plan_reel_appele")
                do {
                    _ = try PageShift.planDriveReplacement(source: root.appendingPathComponent("drive.pdf"), current: current,
                                                           driveRevision: "rév. 2")
                } catch {
                    if let e = error as? ImportError, e == .notAPDF,
                       e.errorDescription == "Ce fichier n'est pas un PDF lisible." { montages.note("erreur_plan_egale_notAPDF") }
                    throw error
                }
            }),
            EffectKind(name: "drive-annulation-avant-effet", drive: true, bare: true, arms: [.nominal],
                       setup: { t, _, _, root in try t.driveSource(root, pages: 3) }, act: { t, model, doc, root in
                let task = Task { @MainActor in try await t.effectReplace(model, doc, root) }
                task.cancel()
                montages.note("tache_annulee_avant_controle")
                try await task.value
            }),
        ]
    }

    // MARK: Outils des scénarios

    /// Retrait préalable réussi (restaurations).
    func effectRemovedFirst(_ model: AppModel, _ doc: LibraryDocument) async throws {
        try await PageShift.removePages(model, document: doc, pages: [0])
        EffectMontages.shared.note("retrait_prealable")
    }

    func effectInput(_ root: URL) throws {
        try writePDF(root.appendingPathComponent("input.pdf"), pages: 4)
        EffectMontages.shared.note("input_pdf_4p")
    }

    /// Octets communs aux trois fixtures « brouillons indécodables » ; cause attendue calculée **ici**, par le vrai
    /// décodeur, jamais lue dans le dump (annexe B).
    func effectUnreadableDrafts(_ doc: LibraryDocument) throws {
        let bytes = Data("illisible".utf8)
        let url = NoteDraftStore.shared.url(documentId: doc.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        EffectMontages.shared.note("brouillons_octets_illisible")
        do { _ = try NoteDraftStore.decode(bytes); XCTFail("octets décodables") } catch {
            EffectNotes.shared.add("attendu_cause_brouillons \(DiagnosticCause.from(error).text)")
        }
    }

    /// PDF courant au nombre de pages différent de celui de la base : la garde de `buildPDF` lève.
    func effectCurrentPDFWithOtherCount(_ model: AppModel, _ doc: LibraryDocument) throws {
        try writePDF(model.storage.url(for: doc.id), pages: doc.pageCount + 1)
        if PDFDocument(url: model.storage.url(for: doc.id))?.pageCount != doc.pageCount {
            EffectMontages.shared.note("pdf_courant_pages_differentes")
        }
    }

    /// Journal v1 au stade `db` posé à la main, PDF au nombre de pages donné.
    func effectOldJournal(_ model: AppModel, _ doc: LibraryDocument, oldCount: Int, newCount: Int, pdfPages: Int) throws {
        let current = try XCTUnwrap(model.database.document(id: doc.id))
        let old = PageShift.Pending(documentId: doc.id, offset: newCount - oldCount, oldCount: oldCount,
                                    oldSize: current.fileSize, newCount: newCount, newSize: 1, stage: "db")
        try writePDF(model.storage.url(for: doc.id), pages: pdfPages)
        try JSONEncoder().encode(old).write(to: markerURL)
        EffectMontages.shared.note("ancien_journal_pose")
    }

    /// Journal de remplacement suspendu, source retirée (PDF Drive absent à la reprise).
    func effectSuspendedReplacement(_ model: AppModel, _ doc: LibraryDocument, _ root: URL) throws {
        try driveSource(root, pages: 3)
        let plan = try drivePlan(root)
        let current = try XCTUnwrap(model.database.document(id: doc.id))
        try writeReplacementJournal(root, oldId: doc.id, oldCount: current.pageCount, oldSize: current.fileSize, plan: plan)
        EffectMontages.shared.note("journal_remplacement_pose")
        try FileManager.default.removeItem(at: plan.source)
        EffectMontages.shared.note("source_retiree")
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
        EffectMontages.shared.note("reservation_tenue_a_l_appel", PageShift.blocksAI(jobKey: "scan|\(documentId)") ? 1 : 0)
        EffectMontages.shared.note("marqueur_absent_a_l_appel", FileManager.default.fileExists(atPath: markerURL.path) ? 0 : 1)
        do { try await body() } catch { release.open(); await holder.value; throw error }
        release.open()
        await holder.value
    }

    func effectNewCourse(_ model: AppModel, _ root: URL) throws {
        let importer = DocumentImporter(storage: model.storage, database: model.database)
        let source = root.appendingPathComponent("drive.pdf")
        if Self.effectsDriveWithContext {
            guard let probe = self as? EffectsHeadProbe else { fatalError("mode contexte sans EffectsHeadProbe") }
            EffectNotes.shared.add("mode - contexte")
            try probe.newCourseWithContext(importer, source)
        } else {
            EffectNotes.shared.add("mode - sans")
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
    /// Une carte de plus dans l'archive : le plan de restauration relu reste valide mais change. `true` seulement si
    /// une ligne a réellement été insérée.
    func effectExtraCard(_ model: AppModel, _ archive: String) throws -> Bool {
        try model.database.writer.write { db in
            guard let pageId = try String.fetchOne(db, sql: "SELECT pageId FROM pageEditRow WHERE editId = ? LIMIT 1",
                                                   arguments: [archive]) else { return false }
            try db.execute(sql: "INSERT INTO pageEditRow (editId, tableName, pageId, rowJSON) VALUES (?, 'card', ?, ?)",
                           arguments: [archive, pageId, Data(#"{"id":{"integer":{"_0":999}}}"#.utf8)])
            return db.changesCount == 1
        }
    }

    func driveSource(_ root: URL, pages: Int, name: String = "drive.pdf", montage: String = "source_drive") throws {
        let (_, merged) = try replacementPlan(root, pages: pages)
        try FileManager.default.moveItem(at: merged, to: root.appendingPathComponent(name))
        EffectMontages.shared.note(montage)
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

    // MARK: Instantanés

    /// r8.1 point 2 (P1.9, option ii) : `temporaryDirectory` ignore `TMPDIR` (mesuré), donc relevé des entrées
    /// `PageEdit-*` du dossier temporaire du processus, **récursif**, au début du scénario et à chaque phase : chemin
    /// relatif → type, taille, date de modification, SHA-256 des fichiers. Énumération ou lecture en échec : l'essai
    /// échoue (`throw`), jamais `[]`. Limite déclarée : un fichier créé puis supprimé entre deux relevés n'est pas vu.
    @MainActor static var effectTemporaryBaseline: [String: String] = [:]
    func effectTemporaryFingerprints() throws -> [String: String] {
        let fm = FileManager.default, top = fm.temporaryDirectory
        var out: [String: String] = [:]
        func visit(_ url: URL, _ rel: String) throws {
            let a = try fm.attributesOfItem(atPath: url.path)
            let type = a[.type] as? FileAttributeType
            let size = (a[.size] as? NSNumber)?.int64Value ?? -1
            let date = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
            var line = "\(type?.rawValue ?? "?") \(size) \(date)"
            if type == .typeRegular {
                line += " " + (try DocumentImporter.sha256(of: url))
            } else if type == .typeDirectory {
                for name in try fm.contentsOfDirectory(atPath: url.path).sorted() {
                    try visit(url.appendingPathComponent(name), rel + "/" + name)
                }
            }
            out[rel] = line
        }
        for name in try fm.contentsOfDirectory(atPath: top.path) where name.hasPrefix("PageEdit-") {
            try visit(top.appendingPathComponent(name), name)
        }
        return out
    }
    /// Dossiers `PageEdit-*` de premier niveau apparus depuis le début du scénario (copiés et comparés comme avant).
    func effectTemporaries(_ now: [String: String]) -> [URL] {
        let before = Set(Self.effectTemporaryBaseline.keys.filter { !$0.contains("/") })
        return Set(now.keys.filter { !$0.contains("/") }).subtracting(before).sorted()
            .map { FileManager.default.temporaryDirectory.appendingPathComponent($0) }
    }
    /// Entrées présentes au début du scénario et modifiées ou disparues depuis (écart sauf égalité avec la base).
    func effectTemporaryDrift(_ now: [String: String]) -> (changed: Int, gone: Int) {
        var changed = 0, gone = 0
        for (rel, print) in Self.effectTemporaryBaseline {
            if let n = now[rel] { if n != print { changed += 1 } } else { gone += 1 }
        }
        return (changed, gone)
    }

    /// Une ligne E3 projetée (P1.6) : zone, niveau ; repli : étape, issue, cause, référence résolue par rôle.
    func effectE3Line(_ item: (call: String, entry: DiagnosticRecorder.Entry)) -> String {
        switch item.entry {
        case .legacy(let level, let zone, let message):
            return "appel=\(item.call) ligne zone=\(zone) niveau=\(level.rawValue) \(message)"
        case .typed(let e):
            let ref = e.ref.map { EffectHashes.shared.name(ofRef: $0.text) } ?? "aucune"
            return "appel=\(item.call) repli zone=\(e.zone.rawValue) niveau=\(e.level.rawValue) etape=\(e.step) "
                + "issue=\(e.outcome.rawValue) cause=\(e.cause.text) ref=\(ref)"
        }
    }

    func dumpEffects(_ name: String, _ phase: String, model: AppModel, root: URL, thrown: Error?, scans: inout Int,
                     hits: Int?, opened: String?) throws {
        guard let out = ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] else { return }
        let dest = URL(fileURLWithPath: out).appendingPathComponent(name).appendingPathComponent(phase)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: root, to: dest.appendingPathComponent("racine"))
        let fingerprints = try effectTemporaryFingerprints()
        let temporaries = effectTemporaries(fingerprints)
        let drift = effectTemporaryDrift(fingerprints)
        if !temporaries.isEmpty {
            let folder = dest.appendingPathComponent("temporaires")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for t in temporaries { try FileManager.default.copyItem(at: t, to: folder.appendingPathComponent(t.lastPathComponent)) }
        }
        var lines = [
            "racine " + root.path,
            "erreur " + (thrown.map { "\(String(reflecting: type(of: $0))) \($0)" } ?? "aucune"),
            "message " + (model.storageRecoveryError ?? "aucun"),
            "analyses_lancees \(DocumentScan.calls.count - scans)",
            "cause " + (thrown.map(effectRawCause) ?? "aucune"),
            "temporaires_preexistants_modifies \(drift.changed)",
            "temporaires_preexistants_disparus \(drift.gone)",
        ]
        if let hits { lines.append("bras_atteint \(hits)") }
        lines += EffectHits.shared.hooks.map { "bras_crochet \($0.0) \($0.1)" }
        if let opened { lines.append("ouvert " + opened) }
        // Relances de la phase, par document et avec l'état de réservation au moment de l'appel (P1.7).
        for call in DocumentScan.calls[scans...] {
            let name = EffectHashes.shared.name(ofId: call.documentId)
            lines.append("relance \(name) reservee=\(call.reserved ? 1 : 0)")
            lines.append("relance_url \(name) stockage=\(call.url == model.storage.url(for: call.documentId).path ? 1 : 0)")
        }
        scans = DocumentScan.calls.count
        lines += EffectNotes.shared.take() + EffectMontages.shared.take()
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("issue.txt"))
        // Flux E3 cumulatif depuis le début du scénario, dans l'ordre d'admission (lignes héritées et replis mêlés).
        let e3 = DiagnosticRecorder.shared.attributed.map(effectE3Line)
        try Data((e3.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("e3.txt"))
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
            PageShift.checkpoint = { if $0 == point { hits.hit(point); throw PowerLoss.simulated } }
        case .cancel(let point):
            PageShift.checkpoint = { if $0 == point { hits.hit(point); throw CancellationError() } }
        case .fault(let site, let code):
            PageShift.fault = { if $0 == site { hits.hit(site); throw NSError(domain: NSCocoaErrorDomain, code: code) } }
        case .offActorFault(let code):
            PageShift.offActorFault.set { _ in hits.hit("corrections.decodage-hors-fil"); throw NSError(domain: NSCocoaErrorDomain, code: code) }
        case .documentOpen:
            model.openDocumentId = target // atteinte comptée au refus reçu, pas ici
            EffectMontages.shared.note("garde.document_ouvert.posee")
        case .backupInProgress:
            LibraryBackupService.inProgress = true
            EffectMontages.shared.note("garde.sauvegarde.posee")
        case .sqlFails(let statement):
            try model.database.writer.write {
                try $0.execute(sql: "CREATE TRIGGER essaiPanne BEFORE \(statement) ON document BEGIN SELECT RAISE(ABORT, 'essai'); END")
            }
            EffectMontages.shared.note("sql.declencheur.\(statement.lowercased()).pose")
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

    /// r8.1 point 4 (P1.2) : bras SQL crédité par le **type** `GRDB.DatabaseError`, le **code étendu**
    /// `SQLITE_CONSTRAINT_TRIGGER` (1811, `RAISE(ABORT)` du déclencheur) et l'**écriture visée** (instruction SQL de
    /// l'erreur sur la table `document`), jamais par le texte `essai`. La cible d'essai n'a pas GRDB : type par son nom
    /// complet, champ `sql` par réflexion.
    nonisolated func effectSQLArm(_ error: Error, statement: String) -> Bool {
        let ns = error as NSError
        let sql = Mirror(reflecting: error).children.first { $0.label == "sql" }.flatMap { $0.value as? String? } ?? nil
        let upper = (sql ?? "").uppercased()
        return String(reflecting: type(of: error)) == "GRDB.DatabaseError" && ns.domain == "GRDB.DatabaseError"
            && ns.code == 1811 && upper.hasPrefix(statement.uppercased()) && upper.contains("\"DOCUMENT\"")
    }

    /// Nom de l'identifiant ouvert (P1.7), relevé juste après l'action, avant les remises à zéro.
    func effectOpened(_ model: AppModel) -> String { model.openDocumentId.map { EffectHashes.shared.name(ofId: $0) } ?? "aucun" }

    /// Un scénario : instantané `0-avant` (après la préparation), action, puis deux reprises (lancement, « Réessayer »).
    /// Le bras agit pendant l'action, ou pendant la première reprise (`armsResume`). `bras_atteint` : déclenchements
    /// réels comptés par le bras ; une garde compte seulement si l'action a reçu un refus (avec montages discriminants et
    /// résultat exact contrôlés à part) ; un déclencheur SQL par type, code étendu et écriture visée (r8.1 point 4). `bras_crochet` : compte par
    /// crochet de la phase.
    func runEffect(_ name: String, kind: EffectKind, arm a: EffectArm) async throws {
        Self.effectTemporaryBaseline = try effectTemporaryFingerprints()
        try await withFixture { model, doc, root in
            _ = try seed(model, doc)
            EffectHashes.shared.reset()
            EffectHashes.shared.declare("document-harnais", doc.id)
            _ = EffectMontages.shared.take()
            _ = EffectNotes.shared.take()
            EffectHits.shared.reset()
            try await kind.setup(self, model, doc, root)
            DiagnosticRecorder.shared.reset()
            var scans = DocumentScan.calls.count
            try dumpEffects(name, "0-avant", model: model, root: root, thrown: nil, scans: &scans, hits: nil, opened: nil)
            let target = try kind.target(model, doc, root)
            EffectHits.shared.reset()
            func counted(_ thrown: Error?) -> Int {
                switch a {
                case .documentOpen, .backupInProgress: return thrown == nil ? 0 : 1
                case .sqlFails(let statement): return thrown.map { effectSQLArm($0, statement: statement) ? 1 : 0 } ?? 0
                default: return EffectHits.shared.count
                }
            }
            var thrown: Error?
            if !kind.armsResume { try self.arm(a, model: model, target: target) }
            do { try await kind.act(self, model, doc, root) } catch { thrown = error }
            let opened = effectOpened(model)
            try await kind.afterAct(self, model, doc, root)
            try disarm(model: model)
            try dumpEffects(name, "1-action", model: model, root: root, thrown: thrown, scans: &scans,
                            hits: kind.armsResume || kind.bare || kind.uncounted ? nil : counted(thrown), opened: opened)
            EffectHits.shared.reset()
            if kind.armsResume { try self.arm(a, model: model, target: target) }
            try await kind.beforeResume(self, model, doc, root, 2)
            PageShift.reconcile(model)
            let resumeHits = kind.armsResume ? counted(nil) : nil
            try await kind.afterResume(self, model, doc, root, 2)
            let opened2 = effectOpened(model)
            try disarm(model: model)
            try dumpEffects(name, "2-reprise", model: model, root: root, thrown: nil, scans: &scans, hits: resumeHits,
                            opened: opened2)
            EffectHits.shared.reset()
            try await kind.beforeResume(self, model, doc, root, 3)
            PageShift.reconcile(model)
            try await kind.afterResume(self, model, doc, root, 3)
            let opened3 = effectOpened(model)
            try disarm(model: model)
            try dumpEffects(name, "3-reprise", model: model, root: root, thrown: nil, scans: &scans, hits: nil, opened: opened3)
        }
    }

    enum EffectsError: Error { case centerNotOwned }

    func effectName(_ prefix: String, _ kind: EffectKind, _ a: EffectArm) -> String {
        kind.bare ? prefix + kind.name : "\(prefix)\(kind.name)-\(a.name)"
    }

    /// Matrice entière ; `driveOnly` : familles Drive seulement (rejouées avec contexte par la copie L10).
    func effectScenarios(prefix: String, driveOnly: Bool) -> [(String, EffectKind, EffectArm)] {
        var out: [(String, EffectKind, EffectArm)] = []
        for kind in Self.effectKinds where !driveOnly || (kind.drive && kind.withContext) {
            for a in kind.arms { out.append((effectName(prefix, kind, a), kind, a)) }
        }
        for (name, scenario) in effectInterleavings {
            out.append(("\(prefix)entrelacement-\(name)", EffectKind(name: name, arms: [.nominal], act: scenario), .nominal))
        }
        guard !driveOnly else { return out }
        for stage in ["cards", "report", "files"] {
            out.append(("journal-ancien-\(stage)", EffectKind(name: stage, setup: { t, _, _, root in
                try t.marker(root, stage: stage)
                EffectMontages.shared.note("marqueur_pose")
            }), .nominal))
        }
        out.append(("journal-illisible", EffectKind(name: "illisible", setup: { _, _, _, root in
            try Data("{".utf8).write(to: root.appendingPathComponent("page-shift.json"))
            EffectMontages.shared.note("marqueur_illisible_pose")
        }), .nominal))
        for absent in [false, true] {
            out.append(("journal-remplacement\(absent ? "-pdf-absent" : "")", EffectKind(name: "r", setup: { t, model, doc, root in
                try t.driveSource(root, pages: 3)
                let plan = try t.drivePlan(root)
                let current = try XCTUnwrap(model.database.document(id: doc.id))
                try t.writeReplacementJournal(root, oldId: doc.id, oldCount: current.pageCount,
                                              oldSize: current.fileSize, plan: plan)
                EffectMontages.shared.note("journal_remplacement_pose")
                if absent {
                    try FileManager.default.removeItem(at: plan.source)
                    EffectMontages.shared.note("source_retiree")
                }
            }), .nominal))
        }
        out.append(("temoin-centre-import-titres", EffectKind(name: "temoin", act: { t, model, _, root in
            try t.effectCenterWitness(model, root)
        }), .nominal))
        return out
    }

    /// Écrit l'énumération (inventaire = scénarios énumérés, P1.1) et l'en-tête de série, puis joue chaque scénario.
    func runEffectsSeries(prefix: String, driveOnly: Bool, mode: String) async throws {
        guard let out = ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] else { return }
        guard DiagnosticRecorder.connectCenter() else { throw EffectsError.centerNotOwned }
        var scenarios = effectScenarios(prefix: prefix, driveOnly: driveOnly)
        // Témoins et mutants : sous-ensemble nommé (jamais un OK complet, le comparateur le sait par l'en-tête).
        if let keys = ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_CLES"] {
            let wanted = Set(keys.split(separator: ",").map(String.init))
            scenarios = scenarios.filter { wanted.contains($0.0) }
        }
        let dir = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let header = ["serie \(mode)", "harnais \(ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_HARNAIS"] ?? "inconnu")",
                      "sous_ensemble \(ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_CLES"] == nil ? 0 : 1)",
                      "temporaires \(FileManager.default.temporaryDirectory.path)"]
        try Data((header.joined(separator: "\n") + "\n").utf8).write(to: dir.appendingPathComponent("serie-\(mode).txt"))
        try Data((scenarios.map(\.0).joined(separator: "\n") + "\n").utf8)
            .write(to: dir.appendingPathComponent("scenarios-\(mode).txt"))
        for (name, kind, a) in scenarios { try await runEffect(name, kind: kind, arm: a) }
    }

    func testEffetsComparesALaBase() async throws {
        guard ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] != nil else {
            throw XCTSkip("comparaison à la base : lancée par scripts/comparer_effets_pageshift.py")
        }
        Self.effectsDriveWithContext = false
        try await runEffectsSeries(prefix: "", driveOnly: false, mode: "sans")
    }

    // MARK: Témoin du chemin du centre (P1.11 a)

    /// Vrai `DocumentImporter` relié au récepteur de production, panne existante `import.titres`, PDF neuf par
    /// empreinte : un repli `import_titres_lecture_base` doit arriver au flux E3 par `DiagnosticCenter.shared`.
    func effectCenterWitness(_ model: AppModel, _ root: URL) throws {
        let source = root.appendingPathComponent("neuf.pdf")
        try writePDF(source, pages: 5)
        let hash = try DocumentImporter.sha256(of: source)
        EffectHashes.shared.declare("source:neuf.pdf", hash)
        let injected = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        EffectNotes.shared.add("attendu_centre cause=\(DiagnosticCause.from(injected).text) ref=source:neuf.pdf")
        let importer = DocumentImporter(storage: model.storage, database: model.database,
                                        fault: { if $0 == "import.titres" { throw injected } },
                                        report: ImportDiagnostics.center)
        _ = try importer.importFile(at: source)
        EffectMontages.shared.note("import_centre_appele")
    }

    // MARK: Entrelacements A/B (contrat § 6), rejoués à l'identique des deux côtés

    func effectSecondDocument(_ model: AppModel) throws -> LibraryDocument {
        let docB = LibraryDocument(id: "document-b", title: "B", originalFileName: "b.pdf", pageCount: 2, fileSize: 1)
        try model.database.save(docB)
        try writePDF(model.storage.url(for: docB.id), pages: 2)
        EffectHashes.shared.declare("document-b", docB.id)
        EffectMontages.shared.note("document_b")
        return docB
    }

    /// B passe ses gardes pendant l'attente de A puis se gare ; A écrit son journal ; l'opération de A relâche B, attend
    /// `resumeA` (par défaut la fin de B), puis exécute `operationA`. Résultat de chaque appel capturé à sa réception.
    func effectInterleave(_ model: AppModel, docA: LibraryDocument, planA: PageShift.DriveReplacement,
                          docB: LibraryDocument, planB: PageShift.DriveReplacement, resumeA: EffectLatch? = nil,
                          operationA: @escaping () async throws -> Int = { 1 },
                          operationB: @escaping () async throws -> Int) async -> () async -> Void {
        let parked = EffectLatch(), release = EffectLatch(), doneB = EffectLatch()
        model.onDrain = {
            model.onDrain = { model.onDrain = nil; parked.open(); await release.wait() }
            Task { @MainActor in
                _ = await self.effectOutcome("B") { try await self.effectDrive(model, docB.id, planB, role: "B", operationB) }
                PageShift.checkpoint = nil
                doneB.open()
            }
            await parked.wait()
        }
        _ = await effectOutcome("A") {
            try await effectDrive(model, docA.id, planA, role: "A") {
                release.open()
                await (resumeA ?? doneB).wait()
                return try await operationA()
            }
        }
        return { await doneB.wait() }
    }

    /// Fenêtre de l'appel B (indices du flux), posée par la fixture aux bornes du vrai appel (r8.1 point 1).
    @MainActor static var effectWindowBStore: Range<Int>?
    var effectWindowB: Range<Int>? {
        get { Self.effectWindowBStore }
        set { Self.effectWindowBStore = newValue }
    }

    /// r8.1 point 1 : oracle **indépendant de la projection** (hors comparateur, des deux côtés) sur la vraie clé
    /// `entrelacement-b-garde-son-journal-a-echoue-au-journal`. Fenêtre de B par les bornes du vrai appel, preuve
    /// d'appel par son résultat capturé ; attendus : mode `sans`, exactement un `block` hérité dans la fenêtre de B,
    /// étiqueté B ; mode `contexte`, aucune ligne héritée dans cette fenêtre ; partout, exactement un repli
    /// `remplacement_journal_non_retire` hors de la fenêtre de B, étiqueté A, de référence A. Verdict écrit dans
    /// `issue.txt` (`oracle_appel …`) et essai en échec sinon.
    func effectAssertCallAttribution(docA: LibraryDocument) {
        var faults: [String] = []
        let items = DiagnosticRecorder.shared.attributed
        let refA = DiagnosticCenter.shared.ref(docA.id).text
        let called = EffectNotes.shared.peek().contains { $0.hasPrefix("resultat B ") }
        if !called { faults.append("B jamais appelé") }
        guard let window = effectWindowB else {
            faults.append("fenêtre de B absente")
            return effectOracleVerdict(faults)
        }
        effectWindowB = nil
        let blocks = items.indices.filter { i in
            if case .legacy(_, _, let m) = items[i].entry { m.hasPrefix("modification des pages à reprendre") } else { false }
        }
        let inB = blocks.filter { window.contains($0) }
        if Self.effectsDriveWithContext {
            if items.indices.contains(where: { i in
                if case .legacy = items[i].entry { window.contains(i) } else { false } }) {
                faults.append("ligne héritée dans la fenêtre de B en mode contexte")
            }
        } else if inB.count != 1 || inB.contains(where: { items[$0].call != "B" }) {
            faults.append("block de B : \(inB.map { items[$0].call })")
        }
        let retrait = items.indices.filter { i in
            if case .typed(let e) = items[i].entry { "\(e.step)" == "remplacement_journal_non_retire" } else { false }
        }
        if retrait.count != 1 { faults.append("replis de retrait : \(retrait.count)") }
        for i in retrait {
            guard case .typed(let e) = items[i].entry else { continue }
            if window.contains(i) { faults.append("repli de retrait dans la fenêtre de B") }
            if items[i].call != "A" { faults.append("repli de retrait sous l'appel \(items[i].call)") }
            if e.ref?.text != refA { faults.append("repli de retrait : référence autre que A") }
        }
        effectOracleVerdict(faults)
    }

    func effectOracleVerdict(_ faults: [String]) {
        EffectNotes.shared.add(faults.isEmpty ? "oracle_appel ok" : "oracle_appel echec " + faults.joined(separator: " ; "))
        if !faults.isEmpty { XCTFail("oracle d'appel (r8.1 point 1) : " + faults.joined(separator: " ; ")) }
    }

    func effectSources(_ root: URL, pagesB: Int) throws -> (PageShift.DriveReplacement, PageShift.DriveReplacement) {
        try driveSource(root, pages: 3, name: "drive-a.pdf", montage: "sources_a_b")
        try driveSource(root, pages: pagesB, name: "drive-b.pdf", montage: "sources_a_b")
        return (try drivePlan(root, name: "drive-a.pdf", pages: 3), try drivePlan(root, name: "drive-b.pdf", pages: pagesB))
    }

    var effectInterleavings: [(String, EffectStep)] {
        let montages = EffectMontages.shared
        return [
            ("b-garde-son-journal-a-echoue-au-journal", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                let (planA, planB) = try t.effectSources(root, pagesB: 4)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                model.onDrain = {
                    model.onDrain = nil
                    PageShift.checkpoint = { name in if name == "database.after" {
                        montages.note("coupure.database.after", role: "B"); throw PowerLoss.simulated } }
                    let debutB = DiagnosticRecorder.shared.entries.count // bornes du vrai appel B (r8.1 point 1)
                    _ = await t.effectOutcome("B") {
                        try await t.effectDrive(model, docB.id, planB, role: "B") {
                            try importer.replace(documentId: docB.id, withFileAt: planB.source, driveRevision: "rév. 2",
                                                 replacingInto: planB.newDocumentId)
                        }
                    }
                    t.effectWindowB = debutB..<DiagnosticRecorder.shared.entries.count
                    PageShift.checkpoint = { name in if name == "journal.before" {
                        montages.note("coupure.journal.before", role: "A"); throw PowerLoss.simulated } }
                }
                PageShift.fault = { if $0 == "remplacement.retrait_journal" {
                    montages.note("panne513.remplacement.retrait_journal", role: "A")
                    throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) } }
                _ = await t.effectOutcome("A") { try await t.effectDrive(model, docA.id, planA, role: "A") { 1 } }
                PageShift.checkpoint = nil
                PageShift.fault = nil
                t.effectAssertCallAttribution(docA: docA)
            }),
            ("a-finit-le-journal-de-b", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                let (planA, planB) = try t.effectSources(root, pagesB: 5)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                let finishB = await t.effectInterleave(model, docA: docA, planA: planA, docB: docB, planB: planB) {
                    _ = try importer.replace(documentId: docB.id, withFileAt: planB.source, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId)
                    montages.note("replace", role: "B")
                    PageShift.checkpoint = { name in if name == "database.after" {
                        montages.note("coupure.database.after", role: "B"); throw PowerLoss.simulated } }
                    return 1
                }
                if try model.database.document(id: planB.newDocumentId) != nil,
                   !FileManager.default.fileExists(atPath: t.markerURL.path) {
                    montages.note("complete.journal_de_b", role: "A")
                }
                await finishB()
            }),
            ("a-atteint-le-pdf-absent-de-b", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                let (planA, planB) = try t.effectSources(root, pagesB: 5)
                let resumeA = EffectLatch(), resumeB = EffectLatch()
                let finishB = await t.effectInterleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                       resumeA: resumeA) {
                    try FileManager.default.removeItem(at: planB.source)
                    montages.note("source_b.retiree", role: "B")
                    resumeA.open()
                    await resumeB.wait()
                    return 1
                }
                if EffectNotes.shared.peek().contains(where: { $0.hasPrefix("resultat A erreur")
                    && $0.contains("Remplacement suspendu : relance") }) {
                    montages.note("garde_pdf.atteinte", role: "A")
                }
                resumeB.open()
                await finishB()
            }),
            ("preuve-de-a-remplacee-par-b", { t, model, docA, root in
                let docB = try t.effectSecondDocument(model)
                let (planA, planB) = try t.effectSources(root, pagesB: 5)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                let finishB = await t.effectInterleave(model, docA: docA, planA: planA, docB: docB, planB: planB,
                                                       operationA: {
                    PageShift.fault = { if $0 == "remplacement.retrait_journal" {
                        montages.note("panne513.remplacement.retrait_journal", role: "A")
                        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) } }
                    montages.note("coupure.operation", role: "A")
                    throw PowerLoss.simulated
                }) {
                    _ = try importer.replace(documentId: docB.id, withFileAt: planB.source, driveRevision: "rév. 2",
                                             replacingInto: planB.newDocumentId)
                    montages.note("replace", role: "B")
                    PageShift.checkpoint = { name in if name == "database.after" {
                        montages.note("coupure.database.after", role: "B"); throw PowerLoss.simulated } }
                    return 1
                }
                PageShift.fault = nil
                await finishB()
            }),
        ]
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GLMOCRKit
import GRDB
import ReaderCore
import SwiftUI
import UniformTypeIdentifiers

/// Sauvegarde complète côté app (#51, C1 ; décisions de NOxygen59 du 29/10/2026) : **tout** le dossier de l'app
/// (`Application Support/Kyokasho`) sauf les modèles d'IA, plus les lectures IA et les traductions de définitions ; les
/// trois bases par l'API de sauvegarde SQLite ; les réglages de l'app. Dictionnaires compris (ceux importés à la main ne
/// se retéléchargent pas). Le fichier va dans le dossier choisi une fois dans Fichiers ; les 10 dernières sont gardées.
/// Hors sauvegarde : modèles (liste seulement), caches, `tmp`, Trousseau, journal de diagnostic, relevé de batterie.
enum LibraryBackupService {
    static let keep = 10
    private static let bookmarkKey = "backup.folderBookmark"
    /// Copies réussies dans le dossier choisi. L'ancienne clé `backup.lastDate` comptait aussi les partages annulés : jamais reprise.
    static let lastBackupKey = "backup.lastFolderCopy"

    static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var kyokasho: URL { support.appendingPathComponent("Kyokasho", isDirectory: true) }

    // MARK: Dossier de sauvegarde (signet de sécurité)

    /// Dossier choisi dans Fichiers (iCloud Drive, Google Drive…), ou `nil`.
    static var folder: URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        // E3 sites 1 et 2 (ReaderCore) : même résolution et même renouvellement, repli journalisé et plafonné.
        return LibraryBackupHousekeeping.resolveFolder(bookmark: data, store: { UserDefaults.standard.set($0, forKey: bookmarkKey) })
    }

    static func setFolder(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: lastBackupKey) // Le nouveau dossier ne contient encore rien.
    }

    static var lastBackup: Date? { UserDefaults.standard.object(forKey: lastBackupKey) as? Date }

    // MARK: Contenu

    /// Réglages de l'app (domaine UserDefaults de Kyōkasho). Aucun secret n'y est rangé : les jetons sont au Trousseau.
    private static func preferencesFile(in work: URL) throws -> URL {
        let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        let url = work.appendingPathComponent("preferences.plist")
        try PropertyListSerialization.data(fromPropertyList: domain, format: .binary, options: 0).write(to: url)
        return url
    }

    @MainActor
    static func source(_ model: AppModel, work: URL) throws -> LibraryBackup.Source {
        var databases: [(path: String, writer: any DatabaseWriter)] = [("kyokasho/kyokasho.sqlite", model.database.writer),
                                                                      ("kyokasho/Review/review.sqlite", model.review.store.writer)]
        if let dictionaries = model.dictionary.database {
            databases.append(("kyokasho/Dictionaries/dictionaries.sqlite", dictionaries.writer))
        }
        // E3 sites 3 et 4 (ReaderCore) : mêmes lectures, même repli (0, liste vide).
        func count(_ writer: any DatabaseWriter, _ table: String) -> Int { LibraryBackupHousekeeping.count(writer, table: table) }
        let models = LibraryBackupHousekeeping.modelNames(in: kyokasho.appendingPathComponent("Models"))
        return LibraryBackup.Source(
            databases: databases,
            folders: [("kyokasho", kyokasho), ("analysis", DocumentAnalysisService.folder)],
            files: [("support/definition-translations.json", support.appendingPathComponent("definition-translations.json")),
                    ("preferences.plist", try preferencesFile(in: work))],
            counts: ["documents": count(model.database.writer, "document"), "notes": count(model.database.writer, "pageComment"),
                     "cartes": count(model.review.store.writer, "card")],
            models: models,
            // Modèles retéléchargeables (plusieurs Go) ; journal transactionnel : la sauvegarde est refusée s'il existe.
            excluded: ["kyokasho/Models", "kyokasho/page-shift.json"])
    }

    // MARK: Sauvegarder

    /// `verifiedSHA256` (R-3) : empreinte de l'archive **déjà vérifiée en entier** (`LibraryBackup.write`), relevée avant la
    /// copie quand l'appelant la demande (`fingerprint`) ; sert à reconnaître la copie relue dans le dossier choisi.
    /// `missing` : ce qui n'a pas pu entrer dans l'archive, à dire à l'écran. `nil` : elle est complète.
    struct Result { let url: URL; let inChosenFolder: Bool; let removed: Int; var verifiedSHA256: String? = nil; var missing: String? = nil }

    /// Sauvegarde en cours : refuse de lancer une IA, une analyse, une modification de pages ou l'import d'un paquet
    /// pendant la copie (revue Codex de e777c68 : un seul contrôle avant la copie ne suffisait pas).
    @MainActor static private(set) var inProgress = false

    /// Écritures au repos, puis sauvegarde dans un dossier privé, déplacée dans le dossier choisi (sinon laissée à
    /// partager). Refusée pendant une modification des pages, une lecture IA ou une analyse.
    @MainActor
    /// `step` (recette 1.5.6, 4.2) : avancement affiché, sur le fil principal — fraction des fichiers écrits, puis
    /// `nil` avec un libellé pour la vérification et la copie, qui ne se mesurent pas.
    /// E4 L3 (`E4-L3-CONTRAT.md`) : enveloppe du parcours `sauvegarde` (ou `sauvegarde_securite`, enfant de `parent`) ;
    /// ouvert avant toute garde, corps appelé une fois, même résultat ou même erreur relancée. Rien d'autre ne change.
    static func backup(_ model: AppModel, fingerprint: Bool = false, parent: DiagnosticJourney? = nil,
                       step: @escaping @MainActor (Double?, String) -> Void = { _, _ in }) async throws -> Result {
        let journey = BackupJourney.backup(parent: parent)
        do {
            try BackupDatabaseGuard.protect(library: model.persistentStorageAvailable,
                                            reviews: model.review.persistentStorageAvailable,
                                            dictionaries: model.dictionary.database != nil,
                                            restoring: parent != nil, root: kyokasho,
                                            safety: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                                                .appendingPathComponent("Paquets de sécurité", isDirectory: true))
            let result = try await performBackup(model, fingerprint: fingerprint, beforeRestore: parent != nil, journey: journey, step: step)
            BackupJourney.backedUp(journey, inChosenFolder: result.inChosenFolder, removed: result.removed)
            return result
        } catch {
            BackupJourney.backupFailed(journey, error: error)
            throw error
        }
    }

    @MainActor
    private static func performBackup(_ model: AppModel, fingerprint: Bool, beforeRestore: Bool, journey: DiagnosticJourney,
                                      step: @escaping @MainActor (Double?, String) -> Void) async throws -> Result {
        guard !inProgress else { throw fail(String(localized: "Une sauvegarde est déjà en cours.")) }
        // R-3 : une restauration est programmée. Une nouvelle sauvegarde pourrait retirer, par la rotation, la copie de
        // sécurité sur laquelle elle s'appuie : refus jusqu'au redémarrage (qui applique la restauration).
        guard !FileManager.default.fileExists(atPath: LibraryRestore.markerURL(support: support).path) else {
            throw fail(String(localized: "Une restauration est prête : ferme puis rouvre l'app avant une nouvelle sauvegarde."))
        }
        guard PageShift.pendingDocumentId == nil, model.storageRecoveryError == nil else {
            throw fail(String(localized: "Une modification des pages doit être reprise avant de sauvegarder."))
        }
        // Garde dans les deux sens (C2.7) : un remplacement Drive peut modifier les fichiers pendant la copie
        // alors qu'aucun journal n'est encore écrit ; `operationInProgress` couvre aussi cette voie.
        guard !PageShift.operationInProgress else {
            throw fail(String(localized: "Une modification des pages est en cours : sauvegarde possible après sa fin."))
        }
        guard AITaskCenter.shared.jobs.isEmpty, DocumentAnalysisService.shared.progress == nil else {
            throw fail(String(localized: "Une lecture IA ou une analyse est en cours : sauvegarde possible après sa fin."))
        }
        guard !model.libraryMutationInProgress else {
            throw fail(String(localized: "Un import, une suppression ou une orientation est en cours : sauvegarde possible après sa fin."))
        }
        inProgress = true
        let activity = ActivityCenter.shared.begin(.backup)
        defer {
            inProgress = false
            ActivityCenter.shared.end(activity)
        }
        // Écritures en file terminées (notes, encre, position, réglages). Brouillons, conversations, lexique et
        // traductions sont écrits d'un bloc (écriture atomique) : la copie voit l'ancienne ou la nouvelle version,
        // jamais un fichier coupé.
        step(nil, String(localized: "Préparation de la sauvegarde…"))
        await model.drainWrites()
        // Chats dont la dernière écriture a échoué : l'archive ne lit que les fichiers, réessayer d'abord.
        for key in ChatLibrary.shared.unsaved { ChatLibrary.shared.retry(key) }
        var chatsMissing = false
        /// Restaurer relance l'app : des messages seulement en mémoire seraient perdus.
        func checkChats() throws {
            chatsMissing = chatsMissing || !ChatLibrary.shared.unsaved.isEmpty
            if beforeRestore, chatsMissing {
                throw fail(String(localized: "Des messages de chat ne sont pas encore enregistrés : libère de la place sur l'iPad, puis recommence."))
            }
        }
        try checkChats()
        let dictionariesMissing = model.dictionary.database == nil
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("BackupApp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let name = LibraryBackup.fileName(at: Date())
        let zip = work.appendingPathComponent(name)
        let version = DocumentPackageService.appVersion
        do {
            let source = try source(model, work: work) // D-7 : son échec efface aussi le dossier de travail
            try await Task.detached(priority: .userInitiated) {
                try LibraryBackup.write(source, to: zip, appVersion: version) { done, total in
                    // Revue D-07 (F8) : file principale, dans l'ordre (un `Task` par palier pouvait arriver en retard).
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { step(Double(done) / Double(max(total, 1)),
                             done == total ? String(localized: "Vérification de la sauvegarde…")
                                           : String(localized: "\(done)/\(total) fichiers")) }
                    }
                }
            }.value
            journey.step("archive") // E4 L3 : archive écrite et relue en entier
            try checkChats() // une réponse finie pendant la copie a pu rater son écriture
        } catch {
            LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface_echec") // E3 site 5
            throw error
        }
        let missing = missingText(dictionaries: dictionariesMissing, chats: chatsMissing, beforeRestore: beforeRestore)
        if missing != nil {
            Diagnostics.error("sauvegarde incomplète : dictionnaires=\(dictionariesMissing ? 1 : 0) chats=\(chatsMissing ? 1 : 0)", "sauvegarde")
        }
        guard let folder else {
            Diagnostics.log("sauvegarde : prête à partager", "sauvegarde") // AV4-04 : sans nom de fichier
            return Result(url: zip, inChosenFolder: false, removed: 0, missing: missing)
        }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let target = folder.appendingPathComponent(name)
        let verified: String?
        do {
            verified = fingerprint ? try DocumentImporter.sha256(of: zip) : nil // R-3 : archive déjà vérifiée en entier
            step(nil, String(localized: "Copie dans « \(folder.lastPathComponent) »…"))
            try fm.copyItem(at: zip, to: target)
        } catch {
            LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface_echec") // D-7 : copie ratée
            throw error
        }
        // Seulement une fois la copie en place : après un simple partage, rien ne prouve qu'elle a été gardée.
        UserDefaults.standard.set(Date(), forKey: lastBackupKey)
        journey.step("copie") // E4 L3 : copiée dans le dossier choisi (avant la rotation)
        LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface") // E3 site 6
        // Incomplète : elle ne pousse dehors aucune ancienne sauvegarde, peut-être la dernière complète.
        let removed = missing == nil ? LibraryBackupHousekeeping.rotate(in: folder, keep: keep) : 0 // E3 site 7
        Diagnostics.log("sauvegarde : écrite, \(removed) ancienne(s) effacée(s)", "sauvegarde") // AV4-04 : sans nom
        return Result(url: target, inChosenFolder: true, removed: removed, verifiedSHA256: verified, missing: missing)
    }

    /// Les dictionnaires se réimportent et les chats restent à l'écran : la sauvegarde des livres, notes et cartes se fait
    /// quand même, en disant ce qui manque.
    private static func missingText(dictionaries: Bool, chats: Bool, beforeRestore: Bool) -> String? {
        guard dictionaries || chats else { return nil }
        return [dictionaries ? String(localized: "Attention, dictionnaires non inclus : leur base ne s'ouvre pas.") : nil,
                chats ? String(localized: "Attention, derniers messages de chat non inclus : l'iPad n'a pas pu les enregistrer. Libère de la place, puis recommence.") : nil,
                beforeRestore ? String(localized: "Une copie de cette base est gardée dans « Paquets de sécurité ».")
                    : String(localized: "Tes anciennes sauvegardes sont toutes gardées.")]
            .compactMap { $0 }.joined(separator: " ")
    }

    // MARK: Restaurer

    /// Restauration inachevée au lancement : aucune base ne doit être ouverte (sinon une bibliothèque vide serait créée
    /// à la place de celle mise de côté). Lu par `AppModel`, `ReviewModel` et `DictionaryModel`.
    nonisolated(unsafe) static var restoreBlocked = false
    nonisolated(unsafe) static var restoreMessage: String?

    /// Réglages propres à **cet** iPad, jamais remplacés par ceux de la sauvegarde (revue Codex de e777c68) : dossier
    /// de sauvegarde, comptes et identifiants clients, diagnostic, relevé de batterie, mises à jour, visite guidée,
    /// moniteur, options de débogage.
    static let devicePreferencePrefixes = ["backup.", "google", "github.", "diagnostics.", "energy.", "update.", "intro.",
                                           "monitor.", "debug", "forceLandscape", "appearance.ipadLibrary."]

    /// Domaine restauré : celui de la sauvegarde, sauf les réglages de l'appareil, gardés tels qu'ils sont ici.
    static func mergedPreferences(restored: [String: Any], current: [String: Any]) -> [String: Any] {
        func isDevice(_ key: String) -> Bool { devicePreferencePrefixes.contains { key.hasPrefix($0) } }
        var out = restored.filter { !isDevice($0.key) }
        for (key, value) in current where isDevice(key) { out[key] = value }
        return out
    }

    private nonisolated(unsafe) static var restoreChecked = false

    /// Au lancement, **avant toute ouverture de base**. Appelée en tête de `AppModel.init` (qui ouvre les bases de
    /// l'app, des cartes et des dictionnaires) et de `KyokashoApp.init` : quel que soit l'ordre réel de création par
    /// SwiftUI, le premier appel l'exécute, une seule fois (revue Codex de e777c68).
    static func applyPendingRestoreOnce() {
        guard !restoreChecked else { return }
        restoreChecked = true
        // D-7 : dossiers de travail des lancements précédents, inchangés depuis 24 h (un partage peut survivre à l'arrêt).
        // Relevé ici, avant toute sauvegarde ; retrait hors du fil principal (un dossier créé après le relevé est épargné).
        let staleBackups = BackupTemporaryPurge.leftovers(in: FileManager.default.temporaryDirectory)
        if !staleBackups.isEmpty { Task.detached(priority: .utility) { BackupTemporaryPurge.remove(staleBackups) } }
        let marker: LibraryRestore.Marker
        do {
            guard let found = try LibraryRestore.pending(support: support) else { return }
            marker = found
        } catch {
            restoreBlocked = true
            restoreMessage = String(localized: "Restauration inachevée : rien n'a été effacé. Ferme puis rouvre l'app. (\(error.localizedDescription))")
            Diagnostics.error("restauration : \(Diagnostics.describe(error))", "sauvegarde")
            return
        }
        // Le nom de l'archive peut avoir été choisi par l'utilisateur dans Fichiers : jamais dans le journal (B-NOMS).
        Diagnostics.write("restauration d'une sauvegarde…", level: .info, area: "sauvegarde", sync: true)
        do {
            let bundle = Bundle.main.bundleIdentifier ?? ""
            let current = UserDefaults.standard.persistentDomain(forName: bundle) ?? [:]
            let outcome = try LibraryRestore.apply(support: support, analysis: DocumentAnalysisService.folder) { domain in
                UserDefaults.standard.setPersistentDomain(mergedPreferences(restored: domain, current: current), forName: bundle)
            }
            restoreMessage = String(localized: "Restauration terminée : « \(marker.backupName) ».")
            UserDefaults.standard.set(marker.backupName, forKey: "backup.lastRestoreName")
            if case .cleanupPending = outcome {
                Diagnostics.error("restauration : copies mises de côté non effacées, nouvel essai au prochain lancement", "sauvegarde")
            }
            Diagnostics.write("restauration terminée", level: .info, area: "sauvegarde", sync: true)
        } catch {
            restoreBlocked = true
            restoreMessage = String(localized: "Restauration inachevée : rien n'a été effacé. Ferme puis rouvre l'app pour la reprendre. (\(error.localizedDescription))")
            Diagnostics.error("restauration : \(Diagnostics.describe(error))", "sauvegarde")
        }
    }

    struct Prepared: Identifiable { let id: String; let name: String; let manifest: LibraryBackup.Manifest }

    /// Étape 1 (rien de modifié) : vérifier et extraire la sauvegarde dans le dossier de préparation.
    /// E4 L3 : enveloppe du parcours `restauration_verification` (même résultat ou même erreur relancée).
    @MainActor
    static func verifyRestore(from file: URL) async throws -> Prepared {
        let journey = BackupJourney.verification()
        do {
            let prepared = try await performVerifyRestore(from: file)
            journey.succeed("restauration_verification")
            return prepared
        } catch {
            BackupJourney.close(journey, "restauration_verification", error: error)
            throw error
        }
    }

    @MainActor
    private static func performVerifyRestore(from file: URL) async throws -> Prepared {
        guard !FileManager.default.fileExists(atPath: LibraryRestore.markerURL(support: support).path) else {
            throw fail(String(localized: "Une restauration est déjà prête : ferme puis rouvre l'app."))
        }
        let id = UUID().uuidString
        let staging = LibraryRestore.stagingURL(support: support, id: id)
        let manifest: LibraryBackup.Manifest
        do {
            manifest = try await Task.detached(priority: .userInitiated) {
                let access = file.startAccessingSecurityScopedResource()
                defer { if access { file.stopAccessingSecurityScopedResource() } }
                return try LibraryBackup.open(file, into: staging)
            }.value
        } catch {
            LibraryBackupHousekeeping.removeTemporary(staging, step: "restauration_preparation_non_effacee_ouverture") // E3 site 8
            throw error
        }
        return Prepared(id: id, name: file.lastPathComponent, manifest: manifest)
    }

    /// Étape 2, après accord : sauvegarde de sécurité de l'état actuel (obligatoire, dans le dossier choisi), vérifiée
    /// sur place (R-3), puis marqueur. La restauration s'applique au prochain lancement de l'app.
    /// E4 L3 : enveloppe du parcours `restauration_confirmation`, parent de la copie de sécurité ; succès = marqueur
    /// écrit (restauration programmée, pas appliquée). Même résultat ou même erreur relancée.
    @MainActor
    static func confirmRestore(_ model: AppModel, _ prepared: Prepared) async throws -> Result {
        let journey = BackupJourney.confirmation()
        do {
            let safety = try await performConfirmRestore(model, prepared, journey: journey)
            journey.succeed("restauration_confirmation")
            return safety
        } catch {
            BackupJourney.close(journey, "restauration_confirmation", error: error)
            throw error
        }
    }

    @MainActor
    private static func performConfirmRestore(_ model: AppModel, _ prepared: Prepared, journey: DiagnosticJourney) async throws -> Result {
        let staging = LibraryRestore.stagingURL(support: support, id: prepared.id)
        do {
            guard folder != nil else { throw fail(String(localized: "Choisis d'abord un dossier de sauvegarde : la copie de sécurité y sera écrite.")) }
            let safety = try await backup(model, fingerprint: true, parent: journey)
            // R-3 : aucun marqueur sans copie de sécurité **réellement** dans le dossier choisi, relue après la rotation
            // (signet relu, fichier présent, même empreinte que l'archive vérifiée). Sinon refus : rien n'est remplacé.
            let refused = fail(String(localized: "La copie de sécurité n'a pas pu être vérifiée dans ton dossier de sauvegarde : rien n'a été remplacé."))
            guard safety.inChosenFolder, let chosen = folder else { throw refused }
            let access = chosen.startAccessingSecurityScopedResource()
            let ready = LibraryRestore.safetyCopyIsReady(at: safety.url, inChosenFolder: safety.inChosenFolder,
                                                         expectedSHA256: safety.verifiedSHA256)
            if access { chosen.stopAccessingSecurityScopedResource() }
            guard ready else { throw refused }
            _ = try LibraryRestore.writeMarker(support: support, id: prepared.id, backupName: prepared.name)
            Diagnostics.log("sauvegarde : restauration prête, copie de sécurité faite", "sauvegarde")
            return safety
        } catch {
            LibraryBackupHousekeeping.removeTemporary(staging, step: "restauration_preparation_non_effacee_confirmation") // E3 site 9
            throw error
        }
    }

    /// Préparation abandonnée : dossier de préparation effacé.
    static func discardRestore(_ prepared: Prepared) {
        LibraryBackupHousekeeping.removeTemporary(LibraryRestore.stagingURL(support: support, id: prepared.id),
                                                  step: "restauration_preparation_non_effacee_abandon") // E3 site 10
        BackupJourney.abandoned() // E4 L3 : après la tentative d'effacement, quel qu'en soit le résultat
    }

    private static func fail(_ text: String) -> NSError {
        NSError(domain: "Kyokasho.Backup", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}

/// Réglages → Fichiers et comptes → Sauvegarde.
struct BackupSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var folderName = LibraryBackupService.folder?.lastPathComponent
    @State private var choosing = false
    @State private var working = false
    /// Avancement de la sauvegarde en cours (recette 1.5.6, 4.2) : fraction (`nil` : étape non mesurée) et libellé.
    @State private var backupStep: (fraction: Double?, label: String)?
    @State private var message: String?
    @State private var shareURL: URL?
    @State private var pickingBackup = false
    @State private var prepared: LibraryBackupService.Prepared?
    @State private var restoreReady = false
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                Button {
                    Task { await run() }
                } label: {
                    Label(working ? String(localized: "Sauvegarde en cours…") : String(localized: "Sauvegarder maintenant"), systemImage: "externaldrive.badge.checkmark")
                }
                .disabled(working)
                if let backupStep {
                    if let fraction = backupStep.fraction {
                        ProgressView(value: fraction) { Text(verbatim: backupStep.label).font(.footnote) }
                    } else {
                        ProgressView { Text(verbatim: backupStep.label).font(.footnote) }
                    }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(Atelier.textSecondary) }
                if let last = LibraryBackupService.lastBackup {
                    LabeledContent("Dernière sauvegarde dans ton dossier", value: last.formatted(date: .abbreviated, time: .shortened))
                }
            } footer: {
                Text("Si tu as choisi un dossier, la sauvegarde y est copiée. Sinon, tu choisis où l'enregistrer ou la partager. Un dossier iCloud ou Google Drive peut la synchroniser en ligne.")
            }
            Section("Ce qu'une sauvegarde remet") {
                contents("Livres, notes, dessins, textes lus, traductions", "checkmark.circle.fill", .green)
                contents("Cartes et historique, conversations, lexique, dictionnaires, réglages", "checkmark.circle.fill", .green)
                contents("Pas les modèles d'IA : ceux de cet iPad sont gardés, les autres sont à retélécharger", "xmark.circle.fill", .red)
                contents("Pas les comptes, ni les réglages propres à cet iPad", "xmark.circle.fill", .red)
                contents("Restaurer remplace toute la bibliothèque", "exclamationmark.triangle.fill", .orange)
            }
            Section {
                Button("Restaurer une sauvegarde…") { pickingBackup = true }.disabled(working)
                if let name = UserDefaults.standard.string(forKey: "backup.lastRestoreName") {
                    LabeledContent("Dernière restauration", value: name)
                }
            } header: {
                Text("Restaurer")
            } footer: {
                Text("La sauvegarde est vérifiée sans rien toucher, puis tu confirmes. Une sauvegarde de sécurité de ta bibliothèque actuelle est faite d'abord dans ton dossier ; la restauration s'applique au prochain lancement de l'app. Les modèles d'IA de l'iPad sont gardés.")
            }
            Section {
                LabeledContent("Dossier", value: folderName ?? String(localized: "aucun"))
                Button(folderName == nil ? String(localized: "Choisir le dossier de sauvegarde…") : String(localized: "Changer de dossier…")) { choosing = true }.disabled(working)
            } footer: {
                Text("Choisis une fois un dossier dans Fichiers (sur l'iPad, iCloud Drive ou Google Drive). Les \(LibraryBackupService.keep) dernières sauvegardes y sont gardées ; seules les plus anciennes sauvegardes de Kyōkasho sont effacées, jamais tes autres fichiers.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Atelier.canvas)
        .navigationTitle("Sauvegarde")
        .sheet(isPresented: $choosing) {
            DocumentPicker(types: [.folder], multiple: false, asCopy: false) { urls in
                guard let url = urls.first else { return }
                do {
                    try LibraryBackupService.setFolder(url)
                    folderName = LibraryBackupService.folder?.lastPathComponent
                } catch { message = String(localized: "Dossier refusé : \(error.localizedDescription)") }
            }
            .ignoresSafeArea()
        }
        // D-7 (choix A de NOxygen59, 10/12/2026) : à la fermeture de la feuille, la purge compte 24 h depuis maintenant.
        .sheet(item: Binding(get: { shareURL.map(SharedFile.init) }, set: {
            guard $0 == nil else { return }
            if let shared = shareURL { BackupTemporaryPurge.markUsed(shared.deletingLastPathComponent()) }
            shareURL = nil
        })) { file in
            ActivityShareSheet(url: file.url)
        }
        .sheet(isPresented: $pickingBackup) {
            DocumentPicker(types: [UTType(filenameExtension: LibraryBackup.fileExtension) ?? .data, .data], multiple: false) { urls in
                guard let url = urls.first else { return }
                Task { await verify(url) }
            }
            .ignoresSafeArea()
        }
        // La sauvegarde vérifiée est passée aux boutons (`presenting`) : la fermeture de l'alerte ne peut pas l'effacer
        // avant l'action. Annuler efface le dossier de préparation.
        .alert("Restaurer cette sauvegarde ?", isPresented: $confirming, presenting: prepared) { p in
            Button("Annuler", role: .cancel) { LibraryBackupService.discardRestore(p); prepared = nil }
            Button("Restaurer", role: .destructive) { Task { await confirm(p) } }
        } message: { p in
            do {
                let c = p.manifest.counts
                Text("« \(p.name) » du \(p.manifest.createdAt.formatted(date: .abbreviated, time: .shortened)) : \(c["documents"] ?? 0) documents, \(c["notes"] ?? 0) notes, \(c["cartes"] ?? 0) cartes. Ta bibliothèque actuelle sera remplacée, après une sauvegarde de sécurité dans ton dossier.")
            }
        }
        .alert("Restauration prête", isPresented: $restoreReady) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Ferme Kyōkasho (balaye-la vers le haut dans le sélecteur d'apps) puis rouvre-la : la restauration se fera au lancement.")
        }
    }

    private func contents(_ text: LocalizedStringKey, _ icon: String, _ tint: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(tint) }
    }

    private func run() async {
        working = true
        message = nil
        do {
            defer { backupStep = nil }
            let result = try await LibraryBackupService.backup(model) { fraction, label in backupStep = (fraction, label) }
            if result.inChosenFolder {
                message = String(localized: "Sauvegarde écrite dans « \(folderName ?? "") »") + (result.removed > 0 ? String(localized: " ; \(result.removed) ancienne(s) effacée(s).") : ".")
            } else {
                message = String(localized: "Sauvegarde prête : choisis où l'enregistrer.")
                shareURL = result.url
            }
            if let missing = result.missing { message = [message, missing].compactMap { $0 }.joined(separator: "\n") }
        } catch {
            message = String(localized: "Sauvegarde impossible : \(error.localizedDescription)")
        }
        working = false
    }

    private func verify(_ url: URL) async {
        working = true
        message = nil
        do { prepared = try await LibraryBackupService.verifyRestore(from: url); confirming = true }
        catch { message = String(localized: "Sauvegarde refusée : \(error.localizedDescription)") }
        working = false
    }

    private func confirm(_ p: LibraryBackupService.Prepared) async {
        prepared = nil
        working = true
        do {
            let safety = try await LibraryBackupService.confirmRestore(model, p)
            message = [String(localized: "Sauvegarde de sécurité écrite : \(safety.url.lastPathComponent)."), safety.missing]
                .compactMap { $0 }.joined(separator: "\n")
            restoreReady = true
        } catch {
            message = String(localized: "Restauration annulée : \(error.localizedDescription)")
        }
        working = false
    }

    private struct SharedFile: Identifiable { let url: URL; var id: String { url.path } }
}

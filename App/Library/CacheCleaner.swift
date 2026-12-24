// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import OCRKit
import ReaderCore
import SwiftUI

/// Nettoyage automatique du cache : quand, relevé des fichiers et effacement. Le choix est dans `CacheCleanup` (testé).
@MainActor
enum CacheCleaner {
    static let enabledKey = "cache.autoClean"
    /// Dernier nettoyage : secondes depuis 1970 et octets libérés (page « Espace de stockage »).
    static let lastDateKey = "cache.lastClean", lastBytesKey = "cache.lastCleanBytes"

    nonisolated static func folder(_ folder: CacheCleanup.Folder) -> URL {
        let fm = FileManager.default
        switch folder {
        case .temporary: return fm.temporaryDirectory
        case .export: return fm.temporaryDirectory.appendingPathComponent(folder.rawValue, isDirectory: true)
        case .equalized, .sharpened, .thumbnails:
            return fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(folder.rawValue, isDirectory: true)
        }
    }

    /// Un travail en cours lit ou écrit peut-être dans le cache ou le dossier temporaire : ni nettoyage automatique,
    /// ni « Effacer le cache ».
    static func isBusy(_ model: AppModel) -> Bool {
        if case .downloading = UpdateInstaller.shared.state { return true }
        switch MorphologyService.shared.state {
        case .downloading, .unpacking: return true
        case .absent, .ready, .failed: break
        }
        return model.libraryMutationInProgress || LibraryBackupService.inProgress || PageShift.operationInProgress
            // `deletingDocumentIds` : aussi posé pendant l'installation d'un paquet.
            || !AITaskCenter.shared.jobs.isEmpty || !AITaskCenter.shared.deletingDocumentIds.isEmpty
            || DocumentAnalysisService.shared.progress != nil || !ModelDownloads.shared.progress.isEmpty
            || DictionaryCatalogService.shared.working != nil || model.dictionary.importState != nil
            // Restauration prête : elle attend la relance de l'app.
            || FileManager.default.fileExists(atPath: LibraryRestore.markerURL(support: LibraryBackupService.support).path)
    }

    /// Livres de la base et hauteur de référence de chacun. `nil` sans base sur le disque : une base de secours vide ferait
    /// passer tous les livres pour supprimés.
    nonisolated static func books(_ database: AppDatabase, persistent: Bool, open: Set<String>) throws -> [String: CacheCleanup.Book]? {
        guard persistent else { return nil }
        return try Dictionary(uniqueKeysWithValues: database.allDocuments().map {
            ($0.id, CacheCleanup.Book(lastUse: $0.lastOpenedAt ?? $0.importedAt,
                                      hasReference: try database.equalizationReference(documentId: $0.id) != nil,
                                      isOpen: open.contains($0.id)))
        })
    }

    /// Bibliothèque affichée, rien par-dessus (export, fusion, Drive, réglages… sont des fenêtres) et aucun travail.
    private static func mayClean(_ model: AppModel) -> Bool {
        let covered = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
        return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
            && model.openDocumentId == nil && model.libraryLoaded && model.persistentStorageAvailable
            && model.storageRecoveryError == nil && !LibraryBackupService.restoreBlocked && !covered && !isBusy(model)
    }

    static func cleanIfDue(_ model: AppModel) async {
        let last = UserDefaults.standard.object(forKey: lastDateKey) as? Double
        guard CacheCleanup.isDue(last: last.map(Date.init(timeIntervalSince1970:))), mayClean(model) else { return }
        let journey = DiagnosticJourney(.app, "cache_nettoyage")
        let database = model.database, open = Set(model.tabs.ids)
        let removals: [CacheCleanup.Removal]
        do {
            removals = try await Task.detached(priority: .utility) {
                guard let books = try CacheCleaner.books(database, persistent: true, open: open) else { return [] }
                return CacheCleanup.removals(try survey(), books: books)
            }.value
        } catch {
            // Pas noté comme fait : les réglages diraient « 0 libéré ». Nouvel essai au prochain retour sur la bibliothèque.
            journey.fail("cache_nettoyage_lecture", error)
            return
        }
        var bytes: Int64 = 0, touched = Set<String>(), temporaries = 0, failure: Error?, interrupted = false
        for removal in removals {
            // Contrôle et effacement d'un fichier dans le même tour du fil principal : un livre ne peut pas s'ouvrir,
            // ni un travail commencer, entre les deux.
            guard !Task.isCancelled, mayClean(model) else { interrupted = true; break }
            if let id = removal.documentId, model.tabs.ids.contains(id) { continue }
            guard let result = ReaderController.ifNoPreparation({ Result { try FileManager.default.removeItem(at: removal.entry.url) } })
            else { interrupted = true; break }
            switch result {
            case .success:
                bytes += removal.entry.bytes
                if let id = removal.documentId { touched.insert(id) }
                if [.temporary, .export].contains(removal.entry.folder) { temporaries += 1 }
            case .failure(let error): if !DiagnosticFileError.isMissing(error) { failure = failure ?? error }
            }
            await Task.yield()
        }
        let counts = [DiagnosticCount("mo", Int(bytes >> 20)), DiagnosticCount("livres", touched.count),
                      DiagnosticCount("temporaires", temporaries)]
        // Interrompu avant d'avoir rien retiré : nouvel essai à la prochaine occasion, pas demain.
        if !interrupted || bytes > 0 { finished(bytes: bytes) }
        if let failure { journey.fail("cache_nettoyage_retrait", failure, counts: counts) }
        else if interrupted { journey.cancel("cache_nettoyage", counts: counts) }
        else { journey.succeed("cache_nettoyage", counts: counts) }
    }

    private static func finished(bytes: Int64) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastDateKey)
        UserDefaults.standard.set(Double(bytes), forKey: lastBytesKey)
    }

    /// Contenu direct des dossiers de la liste fermée ; un dossier absent est vide.
    private nonisolated static func survey() throws -> [CacheCleanup.Entry] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .addedToDirectoryDateKey]
        return try CacheCleanup.Folder.allCases.flatMap { folder -> [CacheCleanup.Entry] in
            let urls: [URL]
            do { urls = try FileManager.default.contentsOfDirectory(at: Self.folder(folder), includingPropertiesForKeys: Array(keys)) }
            catch { if DiagnosticFileError.isMissing(error) { return [] }; throw error }
            return urls.map { url in
                let values = try? url.resourceValues(forKeys: keys) // Illisible : sans date, donc gardé.
                let date = values?.contentModificationDate.flatMap { modified in values?.addedToDirectoryDate.map { max($0, modified) } }
                return CacheCleanup.Entry(folder: folder, url: url, bytes: StorageUsage.size(of: url), date: date)
            }
        }
    }
}

/// Posé sur la bibliothèque : essai à l'ouverture de l'app, au retour dedans et à la fermeture d'un livre. Ouvrir un livre
/// ou quitter l'app annule la tâche, donc arrête le nettoyage.
struct CacheCleaning: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let idle = scenePhase == .active && model.openDocumentId == nil
        content.task(id: idle) {
            guard idle else { return }
            // Laisser passer le lancement et le livre qu'on ouvre tout de suite.
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            await CacheCleaner.cleanIfDue(model)
        }
    }
}

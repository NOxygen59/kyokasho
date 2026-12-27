// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

public enum BackupDatabaseGuard {
    /// Une base de repli ne vaut pas sauvegarde. Avant restauration seulement,
    /// préserver les octets hors du dossier remplacé, y compris journaux SQLite. Dictionnaires seuls indisponibles : la
    /// sauvegarde ordinaire se fait sans eux (l'écran le dit) ; avant restauration, leur base est copiée comme les autres.
    public static func protect(library: Bool, reviews: Bool, dictionaries: Bool, restoring: Bool, root: URL, safety: URL) throws {
        guard !library || !reviews || !dictionaries else { return }
        guard restoring else {
            if library, reviews { return }
            throw NSError(domain: "Kyokasho.Backup", code: 1, userInfo: [NSLocalizedDescriptionKey:
                String(localized: "Sauvegarde impossible : la bibliothèque ou les cartes sont indisponibles.", bundle: .main)])
        }
        let fm = FileManager.default
        let folder = safety.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var files: [URL] = []
        for (available, relative) in [(library, "kyokasho.sqlite"), (reviews, "Review/review.sqlite"),
                                      (dictionaries, "Dictionaries/dictionaries.sqlite")] where !available {
            let file = root.appendingPathComponent(relative)
            do {
                files += try fm.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent.hasPrefix(file.lastPathComponent) }
            } catch CocoaError.fileReadNoSuchFile { continue }
        }
        // Une restauration refusée puis relancée ne refait pas la même copie.
        guard !files.isEmpty, !isCopied(files, in: safety) else { return }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in files { try fm.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent)) }
        } catch {
            // Copie incomplète, faite à l'instant : elle ne vaut rien. L'erreur qui compte est celle de la copie.
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    /// Un dossier a déjà ces fichiers, et eux seuls, avec la même taille et la même date (gardées par la copie).
    private static func isCopied(_ files: [URL], in safety: URL) -> Bool {
        func state(_ files: [URL]) -> [String: [String]]? {
            var found: [String: [String]] = [:]
            for file in files {
                guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = values.fileSize,
                      let date = values.contentModificationDate else { return nil }
                found[file.lastPathComponent] = ["\(size)", "\(date.timeIntervalSince1970)"]
            }
            return found
        }
        guard let wanted = state(files), let folders = try? FileManager.default.contentsOfDirectory(at: safety, includingPropertiesForKeys: nil) else { return false }
        return folders.contains { folder in
            UUID(uuidString: folder.lastPathComponent) != nil
                && (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)).flatMap(state) == wanted
        }
    }
}

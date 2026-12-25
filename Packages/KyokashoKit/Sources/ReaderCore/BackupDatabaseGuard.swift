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
        for (available, relative) in [(library, "kyokasho.sqlite"), (reviews, "Review/review.sqlite"),
                                      (dictionaries, "Dictionaries/dictionaries.sqlite")] where !available {
            let file = root.appendingPathComponent(relative)
            let entries: [URL]
            do { entries = try fm.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil) }
            catch CocoaError.fileReadNoSuchFile { continue }
            for entry in entries where entry.lastPathComponent.hasPrefix(file.lastPathComponent) {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try fm.copyItem(at: entry, to: folder.appendingPathComponent(entry.lastPathComponent))
            }
        }
    }
}

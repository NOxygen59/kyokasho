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
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            for file in files { try fm.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent)) }
        } catch {
            // Copie incomplète, faite à l'instant : elle ne vaut rien. L'erreur qui compte est celle de la copie.
            do { try fm.removeItem(at: folder) } catch {
                LibraryBackupHousekeeping.fallback("sauvegarde_temporaire_non_efface", error, filter: nil, report: LibraryBackupHousekeeping.emitToCenter)
            }
            throw error
        }
    }

    /// Un dossier a déjà ces fichiers, et eux seuls, octet pour octet : une copie abîmée ne compte pas.
    private static func isCopied(_ files: [URL], in safety: URL) -> Bool {
        let fm = FileManager.default, names = Set(files.map(\.lastPathComponent))
        // Dossier absent ou illisible : une copie de plus, jamais une de moins.
        guard let folders = try? fm.contentsOfDirectory(at: safety, includingPropertiesForKeys: nil) else { return false }
        return folders.contains { folder in
            guard UUID(uuidString: folder.lastPathComponent) != nil, let kept = try? fm.contentsOfDirectory(atPath: folder.path) else { return false }
            return Set(kept) == names
                && files.allSatisfy { fm.contentsEqual(atPath: $0.path, andPath: folder.appendingPathComponent($0.lastPathComponent).path) }
        }
    }
}

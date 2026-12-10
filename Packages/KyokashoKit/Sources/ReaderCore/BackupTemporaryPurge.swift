// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// D-7 (amendement accordé par NOxygen59 le 10/12/2026) : purge, au lancement, des dossiers de travail
/// `BackupApp-<UUID>` que la sauvegarde complète laisse dans le dossier temporaire de l'app : la copie « à partager »
/// (aucun dossier choisi), gardée tant que l'app vit parce que rien ne prouve qu'AirDrop ou Fichiers a fini de la lire,
/// et le dossier d'une sauvegarde interrompue par l'arrêt de l'app (revue R2 Codex D-7, passage 1).
///
/// En deux temps : `leftovers(in:)` relève **au lancement, avant toute sauvegarde**, les dossiers des exécutions
/// précédentes ; `remove(_:)` les retire ensuite hors du fil principal. Un dossier créé après le relevé (nouvelle
/// sauvegarde) n'y figure jamais : il ne peut pas être effacé par cette purge. Après un redémarrage, plus rien ne
/// référence ces dossiers (l'adresse partagée vivait dans l'écran, en mémoire).
public enum BackupTemporaryPurge {
    /// Préfixe des dossiers créés par `LibraryBackupService.performBackup` (app), suivi d'un UUID.
    public static let prefix = "BackupApp-"

    /// `true` seulement pour un nom `BackupApp-<UUID>` exact, la forme que crée la sauvegarde.
    static func isWorkFolderName(_ name: String) -> Bool {
        name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
    }

    /// Dossiers `BackupApp-<UUID>` présents dans `folder` (les fichiers de même nom sont ignorés). Dossier absent :
    /// liste vide, sans ligne ; liste illisible : repli `sauvegarde_temporaire_liste_illisible` et liste vide.
    public static func leftovers(in folder: URL,
                                 list: (URL) throws -> [URL] = {
                                     try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
                                 },
                                 report: LibraryBackupHousekeeping.Report = LibraryBackupHousekeeping.emitToCenter) -> [URL] {
        let entries: [URL]
        do { entries = try list(folder) } catch {
            if !DiagnosticFileError.isMissing(error) {
                LibraryBackupHousekeeping.fallback("sauvegarde_temporaire_liste_illisible", error, filter: nil, report: report)
            }
            return []
        }
        return entries.filter { entry in
            var directory: ObjCBool = false
            return isWorkFolderName(entry.lastPathComponent)
                && FileManager.default.fileExists(atPath: entry.path, isDirectory: &directory) && directory.boolValue
        }
    }

    /// Retire chaque dossier relevé ; rend le nombre retiré. Retrait refusé : repli
    /// `sauvegarde_temporaire_ancien_non_efface`, le dossier reste et les suivants sont tentés ; déjà parti : silence.
    @discardableResult
    public static func remove(_ folders: [URL],
                              remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
                              report: LibraryBackupHousekeeping.Report = LibraryBackupHousekeeping.emitToCenter) -> Int {
        var removed = 0
        for folder in folders {
            do {
                try remove(folder)
                removed += 1
            } catch {
                if !DiagnosticFileError.isMissing(error) {
                    LibraryBackupHousekeeping.fallback("sauvegarde_temporaire_ancien_non_efface", error, filter: nil, report: report)
                }
            }
        }
        return removed
    }
}

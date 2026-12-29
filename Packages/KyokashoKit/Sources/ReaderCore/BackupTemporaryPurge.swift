// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// D-7 (amendement accordé par NOxygen59 le 10/12/2026) : purge, au lancement, des dossiers de travail
/// `BackupApp-<UUID>` que la sauvegarde complète laisse dans le dossier temporaire de l'app : la copie « à partager »
/// (aucun dossier choisi), gardée parce que rien ne prouve qu'AirDrop ou Fichiers a fini de la lire, et le dossier
/// d'une sauvegarde interrompue par l'arrêt de l'app (revues R2 Codex D-7, passages 1 et 2). Seuls les dossiers
/// inchangés depuis `minimumAge` sont visés : un partage encore en cours après un redémarrage n'est pas touché.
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

    /// Âge minimal d'un dossier avant sa purge. Une archive remise au partage peut encore être lue par AirDrop ou
    /// Fichiers après un redémarrage de l'app (revue R2 Codex D-7, passage 2) ; aucun transfert ne dure 24 h.
    public static let minimumAge: TimeInterval = 24 * 3600

    /// Date de dernière modification du dossier (création de l'archive dedans).
    public static let modificationDate: (URL) throws -> Date? = {
        try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Dossiers `BackupApp-<UUID>` présents dans `folder` et non modifiés depuis `minimumAge` (fichiers de même nom
    /// ignorés). Dossier absent : liste vide, sans ligne ; liste illisible : repli
    /// `sauvegarde_temporaire_liste_illisible` et liste vide. Date illisible ou absente : dossier gardé (repli
    /// `sauvegarde_temporaire_date_illisible` si la lecture lève) ; date future : gardé.
    public static func leftovers(in folder: URL, now: Date = Date(),
                                 list: (URL) throws -> [URL] = {
                                     try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
                                 },
                                 modified: (URL) throws -> Date? = modificationDate,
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
            guard isWorkFolderName(entry.lastPathComponent),
                  FileManager.default.fileExists(atPath: entry.path, isDirectory: &directory), directory.boolValue else { return false }
            let date: Date?
            do { date = try modified(entry) } catch {
                if !DiagnosticFileError.isMissing(error) {
                    LibraryBackupHousekeeping.fallback("sauvegarde_temporaire_date_illisible", error, filter: nil, report: report)
                }
                return false
            }
            guard let date else { return false }
            return now.timeIntervalSince(date) >= minimumAge
        }
    }

    /// Remet la date du dossier à `now` quand la feuille de partage de son archive se ferme (choix A de NOxygen59,
    /// 10/12/2026, après la revue R2 Codex D-7 passage 3) : le délai de `minimumAge` compte alors depuis la dernière
    /// utilisation connue, pas depuis la création. Seulement pour un dossier `BackupApp-<UUID>` ; échec : repli
    /// `sauvegarde_temporaire_date_non_rafraichie`, le dossier garde son ancienne date ; déjà parti : silence.
    public static func markUsed(_ folder: URL, now: Date = Date(),
                                setDate: (Date, URL) throws -> Void = {
                                    try FileManager.default.setAttributes([.modificationDate: $0], ofItemAtPath: $1.path)
                                },
                                report: LibraryBackupHousekeeping.Report = LibraryBackupHousekeeping.emitToCenter) {
        guard isWorkFolderName(folder.lastPathComponent) else { return }
        do { try setDate(now, folder) } catch {
            if !DiagnosticFileError.isMissing(error) {
                LibraryBackupHousekeeping.fallback("sauvegarde_temporaire_date_non_rafraichie", error, filter: nil, report: report)
            }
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

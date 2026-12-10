// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// D-7 (amendement accordé par NOxygen59 le 10/12/2026) : purge des dossiers de travail `BackupApp-<UUID>` que la
/// sauvegarde complète laisse dans le dossier temporaire de l'app : la copie « à partager » (aucun dossier choisi),
/// gardée pour la feuille de partage, et tout dossier d'une sauvegarde interrompue par l'arrêt de l'app.
///
/// **Invariant d'appel** : seulement quand aucune sauvegarde n'est en cours ni aucune copie en cours de partage, donc
/// au lancement (avant toute sauvegarde) et au début d'une nouvelle sauvegarde (une seule à la fois, feuille de partage
/// précédente fermée : elle est modale sur l'écran qui lance la sauvegarde). Rien d'autre que le préfixe n'est touché.
public enum BackupTemporaryPurge {
    /// Préfixe des dossiers créés par `LibraryBackupService.performBackup` (app).
    public static let prefix = "BackupApp-"

    /// Retire chaque entrée de `folder` dont le nom commence par `prefix` ; rend le nombre d'entrées retirées.
    /// Dossier absent : 0, sans ligne. Liste illisible ou retrait refusé : repli `sauvegarde` (sans nom ni chemin), le
    /// reste continue ; une entrée déjà partie entre la liste et le retrait est silencieuse.
    @discardableResult
    public static func purge(in folder: URL,
                             list: (URL) throws -> [URL] = {
                                 try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
                             },
                             remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
                             report: LibraryBackupHousekeeping.Report = LibraryBackupHousekeeping.emitToCenter) -> Int {
        let entries: [URL]
        do { entries = try list(folder) } catch {
            if !DiagnosticFileError.isMissing(error) {
                LibraryBackupHousekeeping.fallback("sauvegarde_temporaire_liste_illisible", error, filter: nil, report: report)
            }
            return 0
        }
        var removed = 0
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
            do {
                try remove(entry)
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

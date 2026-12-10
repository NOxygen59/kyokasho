// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GRDB

/// Opérations annexes de la sauvegarde complète, **déplacées telles quelles** depuis `LibraryBackupService` (app) pour
/// être testées (PLAN-DIAG-001 E3 tranche 2, avenant AV-DIAG-004 option D). Chaque fonction garde l'appel Foundation ou
/// GRDB d'origine et le **même repli** ; seule une vraie erreur émet un événement `repli` (zone `sauvegarde`, sans
/// référence, sans nom ni chemin). Une absence normale de fichier reste silencieuse, sauf pour la rotation.
///
/// `report` reçoit l'événement après le filtre de plafond (par défaut : le centre de diagnostic) ; les paramètres
/// d'appel (`resolve`, `makeBookmark`, `list`, `remove`) valent l'API réelle par défaut et ne sont remplacés qu'en test.
public enum LibraryBackupHousekeeping {
    public typealias Report = (DiagnosticEvent) -> Void
    public static let emitToCenter: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    /// Fabrique l'événement, l'admet par le filtre (clé : étape et cause de **cet** événement), puis le transmet.
    static func fallback(_ step: StaticString, _ error: Error, filter: DiagnosticOnceFilter?, report: Report) {
        let event = DiagnosticEvent.fallback(step, zone: .sauvegarde, error: error, ref: nil)
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }

    // MARK: Sites 1 et 2 — signet du dossier de sauvegarde

    /// Dossier désigné par le signet, ou `nil` s'il ne se résout pas (site 1). Signet périmé : renouvelé et rangé par
    /// `store` seulement si le renouvellement réussit ; sinon l'URL reste utilisable et l'ancien signet est gardé
    /// (site 2). Lu à chaque affichage des réglages : les deux replis sont plafonnés (une ligne par lancement et cause).
    public static func resolveFolder(bookmark data: Data,
                                     resolve: (Data, inout Bool) throws -> URL = { data, stale in
                                         try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
                                     },
                                     makeBookmark: (URL) throws -> Data = { try $0.bookmarkData() },
                                     store: (Data) -> Void,
                                     filter: DiagnosticOnceFilter = .shared,
                                     report: Report = emitToCenter) -> URL? {
        var stale = false
        let url: URL
        do { url = try resolve(data, &stale) } catch {
            fallback("sauvegarde_signet_illisible", error, filter: filter, report: report)
            return nil
        }
        if stale {
            do { store(try makeBookmark(url)) } catch {
                fallback("sauvegarde_signet_non_rafraichi", error, filter: filter, report: report)
            }
        }
        return url
    }

    // MARK: Sites 3 et 4 — fiche de la sauvegarde

    /// Nombre de lignes de `table` pour la fiche (site 3) ; 0 si la lecture lève ou ne rend rien.
    public static func count(_ writer: any DatabaseWriter, table: String, report: Report = emitToCenter) -> Int {
        do { return try writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)") } ?? 0 } catch {
            fallback("sauvegarde_comptage", error, filter: nil, report: report)
            return 0
        }
    }

    /// Noms visibles du dossier des modèles, triés (site 4). Dossier absent : liste vide, sans ligne.
    public static func modelNames(in folder: URL,
                                  list: (String) throws -> [String] = { try FileManager.default.contentsOfDirectory(atPath: $0) },
                                  report: Report = emitToCenter) -> [String] {
        let names: [String]
        do { names = try list(folder.path) } catch {
            if !DiagnosticFileError.isMissing(error) { fallback("sauvegarde_liste_modeles", error, filter: nil, report: report) }
            names = []
        }
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }

    // MARK: Sites 5, 6, 8, 9 et 10 — dossiers temporaires

    /// Retrait d'un dossier temporaire de sauvegarde ou de préparation de restauration ; l'étape dit lequel. Déjà
    /// absent : silence. Échec : le dossier reste, rien n'est relancé.
    public static func removeTemporary(_ url: URL, step: StaticString,
                                       remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
                                       report: Report = emitToCenter) {
        do { try remove(url) } catch {
            if !DiagnosticFileError.isMissing(error) { fallback(step, error, filter: nil, report: report) }
        }
    }

    // MARK: Site 7 — rotation des sauvegardes

    /// Nombre d'anciennes sauvegardes effacées ; 0 si la rotation lève (celles déjà effacées le restent, comme avant).
    /// **Aucun filtre d'absence** : un dossier choisi disparu ou un retrait interrompu est un vrai repli.
    public static func rotate(in folder: URL, keep: Int, report: Report = emitToCenter) -> Int {
        do { return try LibraryBackup.rotate(in: folder, keep: keep).count } catch {
            fallback("sauvegarde_rotation", error, filter: nil, report: report)
            return 0
        }
    }
}

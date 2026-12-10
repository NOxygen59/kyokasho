// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Opérations à repli silencieux du cœur de l'app, **déplacées telles quelles** depuis `App/AppModel.swift` pour être
/// testées (PLAN-DIAG-001 E3 tranche 7, avenant AV-DIAG-008, inventaire `E3-T7-INVENTAIRE-APPMODEL.md`).
///
/// Chaque fonction garde l'appel d'origine et le même repli ; seule une vraie erreur émet un événement `repli` (jamais
/// un titre, un nom de fichier ni un chemin ; référence courte du document seulement si l'identifiant est en main).
/// L'annulation n'est jamais un repli. Les paramètres `read…`/`remove…` valent l'appel réel ; un test les remplace par une
/// fermeture qui compte puis appelle ce même appel.
public enum AppModelOperations {
    public typealias Report = (DiagnosticEvent) -> Void
    public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    static func fallback(_ step: StaticString, _ zone: DiagnosticZone, _ error: Error, documentId: String? = nil,
                         filter: DiagnosticOnceFilter?, report: Report) {
        if error is CancellationError { return }
        let event = DiagnosticEvent.fallback(step, zone: zone, error: error,
                                             ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }

    // MARK: Lancement

    /// Site 2 : dossier des bancs d'essai (`Bench`), créé avec ses dossiers intermédiaires ; échec → dossier absent comme
    /// avant, avec un événement. Un dossier déjà présent n'est pas une erreur.
    public static func createFolder(_ url: URL, report: Report = center,
                                    create: (URL) throws -> Void = {
                                        try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
                                    }) {
        do { try create(url) } catch { fallback("app_dossier_bench", .app, error, filter: nil, report: report) }
    }

    /// Réglage lu au lancement et indicateur d'échec (sites 3 et 4, classe c).
    public struct LoadedSetting<Value> {
        public let value: Value
        /// Vrai seulement si une lecture SQL ou un décodage a échoué (clé absente : faux).
        public let failed: Bool
    }

    /// Sites 3 et 4 : réglages de l'app et du lecteur. Lecture **stricte** (`storedValueStrictly`) : même clé, même requête,
    /// même décodeur que `appSettings()`/`readerDefaults()`, qui restent inchangées ; la seule différence est qu'un JSON
    /// illisible lève au lieu de rendre `nil`. Repli identique (le défaut), avec un événement et `failed` vrai : l'app
    /// affiche alors son message de lancement.
    public static func appSettings(_ database: AppDatabase, report: Report = center,
                                   read: ((AppDatabase) throws -> AppSettings?)? = nil) -> LoadedSetting<AppSettings> {
        // Défaut : lecture stricte de la même clé (constante interne au module, d'où le `nil` en paramètre).
        let read = read ?? { try $0.storedValueStrictly(AppSettings.self, forKey: AppDatabase.appSettingsKey) }
        do { return LoadedSetting(value: try read(database) ?? AppSettings(), failed: false) } catch {
            fallback("reglages_app_illisibles", .app, error, filter: nil, report: report)
            // Une annulation n'est pas un réglage illisible : même défaut, sans message.
            return LoadedSetting(value: AppSettings(), failed: !(error is CancellationError))
        }
    }

    public static func readerDefaults(_ database: AppDatabase, report: Report = center,
                                      read: ((AppDatabase) throws -> ReaderSettings?)? = nil) -> LoadedSetting<ReaderSettings> {
        // Défaut : lecture stricte de la même clé (constante interne au module, d'où le `nil` en paramètre).
        let read = read ?? { try $0.storedValueStrictly(ReaderSettings.self, forKey: AppDatabase.readerDefaultsKey) }
        do { return LoadedSetting(value: try read(database) ?? .default, failed: false) } catch {
            fallback("reglages_lecteur_illisibles", .app, error, filter: nil, report: report)
            // Une annulation n'est pas un réglage illisible : même défaut, sans message.
            return LoadedSetting(value: .default, failed: !(error is CancellationError))
        }
    }

    // MARK: Bibliothèque

    /// Site 5 : dossiers lus tout de suite au lancement ; échec → aucun dossier (le flux suivant relit), avec un événement.
    public static func folders(_ database: AppDatabase, report: Report = center,
                               read: (AppDatabase) throws -> LibraryFolders = { try $0.libraryFolders() }) -> LibraryFolders {
        do { return try read(database) } catch {
            fallback("bibliotheque_dossiers_lecture", .bibliotheque, error, filter: nil, report: report)
            return LibraryFolders()
        }
    }

    /// Site 6 : copie locale d'un fichier importé, retirée après l'import. Absente → silence ; autre échec → copie laissée
    /// comme avant, avec un événement plafonné.
    public static func removeImportedCopy(_ url: URL, filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                          remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        do { try remove(url) } catch {
            if DiagnosticFileError.isMissing(error) { return }
            fallback("import_copie_non_effacee", .importation, error, filter: filter, report: report)
        }
    }

    /// Sites 7 et 10 : relecture de la liste des documents (restauration depuis la corbeille, effacement en échec).
    /// Échec → la liste déjà en mémoire (`current`), comme avant, avec un événement à l'étape du site.
    public static func documents(_ database: AppDatabase, step: StaticString, current: [LibraryDocument], report: Report = center,
                                 read: (AppDatabase) throws -> [LibraryDocument] = { try $0.allDocuments() }) -> [LibraryDocument] {
        do { return try read(database) } catch {
            fallback(step, .bibliotheque, error, filter: nil, report: report)
            return current
        }
    }

    /// Site 8 : numéros imprimés relus après une modification des pages ; échec → `[:]` comme avant, événement plafonné.
    public static func printedNumbers(_ database: AppDatabase, filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                      read: (AppDatabase) throws -> [String: [Int?]] = { try $0.printedNumbers() }) -> [String: [Int?]] {
        do { return try read(database) } catch {
            fallback("pages_numeros_imprimes_lecture", .pages, error, filter: filter, report: report)
            return [:]
        }
    }

    /// Site 9 : brouillons de notes d'un document effacé. `NoteDraftStore.removeAll` ne lève pas si le fichier manque au
    /// prétest ; s'il disparaît entre ce prétest et le retrait, l'« introuvable » de premier niveau reste silencieux
    /// (`DiagnosticFileError.isMissing`). Une vraie panne laisse le fichier comme avant, avec un événement (référence du
    /// document), et l'effacement continue.
    public static func removeDrafts(documentId: String, report: Report = center,
                                    remove: (String) throws -> Void = { try NoteDraftStore.shared.removeAll(documentId: $0) }) {
        do { try remove(documentId) } catch {
            if DiagnosticFileError.isMissing(error) { return }
            fallback("suppression_brouillons_non_effaces", .bibliotheque, error, documentId: documentId, filter: nil, report: report)
        }
    }
}

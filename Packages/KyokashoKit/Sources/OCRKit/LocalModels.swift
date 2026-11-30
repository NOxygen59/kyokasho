// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CryptoKit
import DiagnosticKit
import Foundation

/// Modèles MLX importés à la main par NOxygen59 (PLAN-MODLOC-001, E2 ; DEC-05 = A et avenant AV-MODLOC-01, décidés le
/// 13/11/2026) : un **dossier** choisi dans Fichiers, vérifié en place, puis **déplacé** dans
/// `Models/local-<nom>/` (copié seulement si iOS refuse le déplacement, après contrôle de la place libre).
///
/// Invariants :
/// - un modèle n'est visible (`installed`) que si son dossier final existe **et** contient `local.json`, écrit dans le
///   dossier de préparation **avant** le renommage final : jamais de modèle à moitié installé dans la liste ;
/// - la préparation se fait dans `Models/.import-<uuid>/`, sur le même disque, puis un seul renommage la rend visible ;
///   un échec (ou une app tuée) laisse au pire un dossier `.import-*`, ignoré par la liste et effacé par `removeLeftovers` ;
/// - un nom déjà pris est refusé (jamais d'écrasement d'un modèle existant, officiel ou importé) ;
/// - la validation ne lit que de petits fichiers (`config.json`, l'index des poids) : aucun poids n'est chargé ici.
public enum LocalModels {
    /// Architectures que la fabrique MLX de l'app sait charger pour le chat (au départ, la famille Qwen3.5).
    public static let supportedTypes: Set<String> = ["qwen3_5"]
    /// Fichiers indispensables au chargement par la fabrique MLX de l'app (revue R2 E2, C2) ; le gabarit de conversation
    /// peut aussi se trouver dans `tokenizer_config.json` (`chat_template`), voir `validate`.
    public static let requiredFiles = ["config.json", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json",
                                       "processor_config.json"]
    static let prefix = "local-"
    static let infoFile = "local.json"
    static let stagingPrefix = ".import-"
    static let copyMarker = ".copie"

    // MARK: Diagnostics (PLAN-DIAG-001 E3 tranche 8, AV-DIAG-009)

    /// Reçoit l'événement `repli` après le filtre (par défaut : le centre de diagnostic).
    public typealias Report = (DiagnosticEvent) -> Void
    public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    /// Point d'injection **réservé aux tests** (même usage que `PageShift.fault`, tranche 1) : `nil` dans l'app, jamais
    /// posé hors des tests. Appelé juste avant une opération dont la panne n'est pas provocable de façon déterministe sur
    /// un dossier de test (même parent à l'aller et au retour, retrait d'un dossier vide…) ; une erreur levée y prend le
    /// chemin de production réel du `catch`. Clés : `lien`, `fiche_ecriture`, `preparation_retrait`, `retour_fiche`,
    /// `apres_fiche`, `retour_dossier`, `place_libre`, `preparation_vide_retrait`, `json_decodage`, `recuperation_deplacement`.
    nonisolated(unsafe) static var fault: ((String) throws -> Void)?
    /// Observation **réservée aux tests**, sans effet (ne lève pas) : `nil` dans l'app. Clé : `retour_tokenizer` (juste avant
    /// la remise du tokenizer d'origine, après le retrait de la fiche).
    nonisolated(unsafe) static var trace: ((String) -> Void)?

    /// Annulation, sous les deux formes reconnues par la fabrique (`CancellationError`, Cocoa `NSUserCancelledError`).
    static func isCancellation(_ error: Error) -> Bool { DiagnosticCause.from(error) == .annulee }

    /// Vraie panne : ni annulation, ni (si `skipMissing`) absence normale de premier niveau. Décide aussi des signaux.
    static func isFailure(_ error: Error, skipMissing: Bool) -> Bool {
        !isCancellation(error) && !(skipMissing && DiagnosticFileError.isMissing(error))
    }

    /// Vraie erreur rattrapée : même repli qu'avant, une ligne (zone `modeles`, ni nom ni chemin). L'annulation n'est jamais
    /// un repli ; `skipMissing` laisse silencieuse l'absence normale d'un fichier (premier niveau seulement), à réserver aux
    /// lectures et retraits, jamais à un déplacement ni à une création. Le filtre ne change ni le repli ni les signaux.
    static func fallback(_ step: StaticString, _ error: Error, skipMissing: Bool = false, filter: DiagnosticOnceFilter?,
                         report: Report) {
        if isCancellation(error) { return }
        if skipMissing, DiagnosticFileError.isMissing(error) { return }
        let event = DiagnosticEvent.fallback(step, zone: .modeles, error: error, ref: nil)
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }

    /// Lit puis décode un petit fichier JSON ; `nil` comme avant pour toute raison (absent, illisible, JSON abîmé, racine
    /// non objet). Seule une vraie erreur levée émet ; l'absence normale reste silencieuse.
    static func jsonObject(_ url: URL, step: StaticString, filter: DiagnosticOnceFilter?, report: Report) -> [String: Any]? {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            fallback(step, error, skipMissing: true, filter: filter, report: report)   // lecture : absence normale silencieuse
            return nil
        }
        do { try fault?("json_decodage"); return try JSONSerialization.jsonObject(with: data) as? [String: Any] } catch {
            fallback(step, error, filter: filter, report: report)   // décodage : jamais traité comme une absence
            return nil
        }
    }

    public struct Info: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let modelType: String
        public let size: Int64
        public let importedAt: Date

        public init(id: String, name: String, modelType: String, size: Int64, importedAt: Date) {
            self.id = id
            self.name = name
            self.modelType = modelType
            self.size = size
            self.importedAt = importedAt
        }
    }

    public struct Candidate: Equatable, Sendable {
        public let id: String
        public let name: String
        public let modelType: String
        public let size: Int64
    }

    public enum ImportError: LocalizedError, Equatable {
        case unreadableConfig, unsupported(String), missing([String]), alreadyInstalled(String), notEnoughSpace(needed: Int64, free: Int64)
        case keptAside(String)
        case badWeights(String), alreadyHasInfo, unknownFreeSpace, symbolicLink(String), unreadableTokenizer

        public var errorDescription: String? {
            switch self {
            case .unreadableConfig:
                return String(localized: "Ce dossier n'est pas un modèle MLX : config.json absent ou illisible.", bundle: .main)
            case .unsupported(let type):
                return String(localized: "Architecture « \(type) » pas encore prise en charge (seulement Qwen3.5).", bundle: .main)
            case .missing(let files):
                return String(localized: "Fichiers manquants : \(files.joined(separator: ", ")).", bundle: .main)
            case .alreadyInstalled(let name):
                return String(localized: "Un modèle « \(name) » est déjà installé : supprime-le d'abord.", bundle: .main)
            case .unreadableTokenizer:
                return String(localized: "tokenizer_config.json est illisible : le modèle a peut-être été abîmé pendant le transfert.", bundle: .main)
            case .badWeights(let detail):
                return String(localized: "Poids du modèle incomplets : \(detail).", bundle: .main)
            case .alreadyHasInfo:
                return String(localized: "Ce dossier contient déjà un fichier local.json : choisis le dossier d'origine du modèle.", bundle: .main)
            case .unknownFreeSpace:
                return String(localized: "Place libre inconnue : la copie n'est pas lancée. Place le dossier dans « Sur mon iPad » pour qu'il soit déplacé.", bundle: .main)
            case .symbolicLink(let name):
                return String(localized: "« \(name) » est un lien, pas un vrai fichier : copie le modèle complet dans le dossier.", bundle: .main)
            case .keptAside(let path):
                return String(localized: "Import interrompu : ton dossier est gardé dans \(path).", bundle: .main)
            case .notEnoughSpace(let needed, let free):
                let f = ByteCountFormatter()
                return String(localized: "Place insuffisante : \(f.string(fromByteCount: needed)) nécessaires, \(f.string(fromByteCount: free)) libres.", bundle: .main)
            }
        }
    }

    // MARK: Validation (avant tout déplacement)

    /// Vérifie le dossier en place : `config.json` lisible, architecture prise en charge, fichiers obligatoires et poids
    /// complets (fichier unique, ou toutes les parties citées par `model.safetensors.index.json`).
    public static func validate(_ folder: URL, filter: DiagnosticOnceFilter = .shared, report: Report = center) throws -> Candidate {
        let fm = FileManager.default
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        func size(_ name: String) -> Int64? {
            let values: URLResourceValues?
            do { values = try file(name).resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]) } catch {
                fallback("modele_taille_illisible", error, skipMissing: true, filter: filter, report: report)
                values = nil
            }
            guard values?.isRegularFile == true else { return nil }
            return Int64(values?.fileSize ?? 0)
        }
        guard let config = jsonObject(file("config.json"), step: "modele_config_illisible", filter: nil, report: report)
        else { throw ImportError.unreadableConfig }
        // Revue R2 E2 (C9) : certains convertisseurs ne mettent le type que dans `text_config`.
        let type = (config["model_type"] as? String) ?? ((config["text_config"] as? [String: Any])?["model_type"] as? String) ?? ""
        guard supportedTypes.contains(type) else { throw ImportError.unsupported(type.isEmpty ? "?" : type) }
        // C7 : un `local.json` déjà présent serait écrasé ; C14 : un lien arriverait cassé après une copie.
        guard !fm.fileExists(atPath: file(infoFile).path) else { throw ImportError.alreadyHasInfo }
        let names: [String]
        do { names = try fm.contentsOfDirectory(atPath: folder.path) } catch {
            fallback("modele_dossier_liste", error, filter: nil, report: report)
            names = []
        }
        for name in names where !name.hasPrefix(".") {
            let link: Bool
            do { try fault?("lien"); link = try file(name).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true } catch {
                fallback("modele_lien_verification", error, skipMissing: true, filter: filter, report: report)
                link = false
            }
            if link { throw ImportError.symbolicLink(name) }
        }
        var missing = requiredFiles.filter { size($0) == nil }
        // Revue R2 MODLOC E3 (n°6) : lu une fois, ici ; illisible = refusé avant tout déplacement.
        var template = false
        if size("tokenizer_config.json") != nil {
            guard let tokenizer = jsonObject(file("tokenizer_config.json"), step: "modele_tokenizer_illisible", filter: nil,
                                             report: report) else {
                throw ImportError.unreadableTokenizer
            }
            template = tokenizer["chat_template"] != nil
        }
        if !template && size("chat_template.jinja") == nil && size("chat_template.json") == nil { missing.append("chat_template.jinja") }
        // C3 : poids entiers = chaque fichier présent et non vide, et, avec un index, toutes ses parties au moins aussi
        // grosses que la taille annoncée (`metadata.total_size`, en-têtes en plus).
        if fm.fileExists(atPath: file("model.safetensors.index.json").path) {
            guard let json = jsonObject(file("model.safetensors.index.json"), step: "modele_index_illisible", filter: nil,
                                        report: report),
                  let map = json["weight_map"] as? [String: String], !map.isEmpty else {
                throw ImportError.badWeights(String(localized: "index des poids illisible ou vide", bundle: .main))
            }
            let parts = Set(map.values).sorted()
            missing += parts.filter { size($0) == nil }
            if missing.isEmpty {
                let total = parts.compactMap { size($0) }.reduce(0, +)
                if parts.contains(where: { size($0) == 0 }) {
                    throw ImportError.badWeights(String(localized: "une partie des poids est vide", bundle: .main))
                }
                if let announced = (json["metadata"] as? [String: Any])?["total_size"] as? NSNumber, total < announced.int64Value {
                    throw ImportError.badWeights(String(localized: "\(total) octets pour \(announced.int64Value) annoncés", bundle: .main))
                }
            }
        } else if let weights = size("model.safetensors") {
            if weights == 0 { throw ImportError.badWeights(String(localized: "model.safetensors est vide", bundle: .main)) }
        } else {
            missing.append("model.safetensors")
        }
        guard missing.isEmpty else { throw ImportError.missing(missing) }
        let name = folder.lastPathComponent
        return Candidate(id: id(for: name), name: name, modelType: type, size: try Self.size(of: folder))
    }

    /// Identifiant stable et sûr pour un nom de dossier : `local-` + lettres, chiffres, `.`, `_`, `-` (le reste devient `-`).
    public static func id(for name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let folded = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
        let cleaned = String(folded.unicodeScalars.map { $0.isASCII && allowed.contains($0) ? Character($0) : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        // Revue R2 E2 (C5) : un nom qui garde des caractères non latins (japonais, emoji) reçoit une courte empreinte
        // du nom d'origine, pour que deux dossiers différents ne donnent jamais le même identifiant.
        let base = String((cleaned.isEmpty ? "modele" : cleaned).prefix(80)).lowercased()
        guard folded.unicodeScalars.contains(where: { !$0.isASCII }) else { return prefix + base }
        let digest = SHA256.hash(data: Data(name.precomposedStringWithCanonicalMapping.utf8))
        return prefix + base + "-" + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Installation

    public enum Method: Equatable, Sendable { case moved, copied }

    /// Installe le dossier validé dans `root` : déplacement si iOS le permet, sinon copie (place libre vérifiée avant,
    /// + 10 %). `available` : place libre imposée (tests) ; `nil` = celle du disque de `root`. Tout ou rien.
    /// Le dossier de NOxygen59 n'est **jamais** perdu : après un déplacement, toute erreur le remet à sa place ; si même
    /// ce retour échoue, le dossier de préparation est gardé (pas effacé) et l'erreur le dit.
    @discardableResult
    public static func install(_ folder: URL, into root: URL, available: () -> Int64? = { nil },
                               now: Date = Date(), filter: DiagnosticOnceFilter = .shared,
                               report: Report = center) throws -> (Info, Method) {
        let candidate = try validate(folder, filter: filter, report: report)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let final = root.appendingPathComponent(candidate.id, isDirectory: true)
        guard !fm.fileExists(atPath: final.path) else { throw ImportError.alreadyInstalled(candidate.name) }
        let staging = root.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let prepared = staging.appendingPathComponent(candidate.id, isDirectory: true)
        var method = Method.copied
        do {
            do {
                try fm.moveItem(at: folder, to: prepared)
                method = .moved
            } catch {
                // Déplacement refusé (autre fournisseur, iCloud, droits) : copie, seulement si la place suffit.
                let needed = candidate.size + candidate.size / 10
                guard let free = available() ?? freeSpace(at: root, report: report) else { throw ImportError.unknownFreeSpace }
                if free < needed { throw ImportError.notEnoughSpace(needed: needed, free: free) }
                // Marque « copie » : seul ce genre de préparation peut être effacé au lancement (`removeLeftovers`).
                try Data().write(to: staging.appendingPathComponent(copyMarker))
                try fm.copyItem(at: folder, to: prepared)
            }
            try normalizeTokenizer(in: prepared)
            let info = Info(id: candidate.id, name: candidate.name, modelType: candidate.modelType, size: candidate.size,
                            importedAt: now)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try fault?("fiche_ecriture")
            try encoder.encode(info).write(to: prepared.appendingPathComponent(infoFile), options: .atomic)
            try fault?("apres_fiche")
            try fm.moveItem(at: prepared, to: final)
            do { try fault?("preparation_retrait"); try fm.removeItem(at: staging) } catch {
                fallback("modele_preparation_non_effacee", error, skipMissing: true, filter: nil, report: report)
            }
            invalidate(root)
            return (info, method)
        } catch {
            if method == .moved {
                do { try fault?("retour_fiche"); try fm.removeItem(at: prepared.appendingPathComponent(infoFile)) } catch {
                    fallback("modele_retour_fiche_non_effacee", error, skipMissing: true, filter: nil, report: report)
                }
                // Revue R2 MODLOC E3 (n°7) : le dossier rendu est exactement celui de départ (tokenizer d'origine remis).
                trace?("retour_tokenizer")
                restoreTokenizer(in: prepared, report: report)
                do { try fault?("retour_dossier"); try fm.moveItem(at: prepared, to: folder) } catch let back {
                    fallback("modele_retour_dossier", back, filter: nil, report: report)
                    throw ImportError.keptAside(staging.path)   // dossier gardé tel quel, jamais effacé
                }
            }
            do { try fm.removeItem(at: staging) } catch let cleanup {
                fallback("modele_preparation_echec_non_effacee", cleanup, skipMissing: true, filter: nil, report: report)
            }
            throw error
        }
    }

    /// Noms de tokenizer écrits par certains convertisseurs (mlx-vlm 0.7) pour Qwen3.5, inconnus de `swift-transformers`,
    /// alors que le découpage est le BPE ordinaire que le Qwen3.5 officiel déclare `TokenizersBackend` (essai sur Mac du
    /// 13/11/2026 : `unsupportedTokenizer("Qwen3_5Tokenizer")`).
    static let tokenizerAliases = ["Qwen3_5Tokenizer": "TokenizersBackend", "Qwen3_5TokenizerFast": "TokenizersBackend"]

    /// Remplace un nom de tokenizer inconnu par son équivalent connu dans `tokenizer_config.json` du modèle **installé**
    /// (jamais ailleurs) ; l'original est gardé tel quel à côté (`tokenizer_config.original.json`). Renvoie l'ancien nom.
    @discardableResult
    public static func normalizeTokenizer(in folder: URL) throws -> String? {
        let config = folder.appendingPathComponent("tokenizer_config.json")
        let data = try Data(contentsOf: config)
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["tokenizer_class"] as? String, let known = tokenizerAliases[current] else { return nil }
        let backup = folder.appendingPathComponent("tokenizer_config.original.json")
        if !FileManager.default.fileExists(atPath: backup.path) { try data.write(to: backup, options: .atomic) }
        json["tokenizer_class"] = known
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: config, options: .atomic)
        return current
    }

    /// Remet `tokenizer_config.json` d'origine (s'il avait été corrigé) et retire la copie de sauvegarde.
    static func restoreTokenizer(in folder: URL, report: Report = center) {
        let fm = FileManager.default
        let backup = folder.appendingPathComponent("tokenizer_config.original.json")
        let config = folder.appendingPathComponent("tokenizer_config.json")
        guard fm.fileExists(atPath: backup.path) else { return }
        let removed: Bool
        do { try fm.removeItem(at: config); removed = true } catch {
            fallback("modele_tokenizer_retour_retrait", error, skipMissing: true, filter: nil, report: report)
            removed = false
        }
        if removed || !fm.fileExists(atPath: config.path) {
            do { try fm.moveItem(at: backup, to: config) } catch {
                fallback("modele_tokenizer_retour_remise", error, filter: nil, report: report)
            }
        }
    }

    /// Place libre du disque de `url` (nil si inconnue).
    public static func freeSpace(at url: URL?, report: Report = center) -> Int64? {
        let target = url ?? FileManager.default.temporaryDirectory
        do {
            try fault?("place_libre")
            return try target.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        } catch {
            fallback("modele_place_libre", error, filter: nil, report: report)
            return nil
        }
    }

    // MARK: Liste, spécification, suppression

    /// Modèles importés complets (dossier `local-*` avec `local.json`), par nom.
    public static func installed(in root: URL) -> [Info] {
        installedReport(in: root).infos
    }

    /// Comme `installed`, avec `unreadable` vrai si le dossier des modèles ou la fiche d'un modèle n'a pas pu être lu pour
    /// une vraie erreur (AV-DIAG-009 AV9-02, classe c) : le modèle reste masqué comme avant, l'app affiche un message.
    /// Dossier ou fiche absents : cas normaux, silencieux et sans signal. Fiche d'un autre identifiant : masquée sans signal.
    public static func installedReport(in root: URL, filter: DiagnosticOnceFilter = .shared,
                                       report: Report = center) -> (infos: [Info], unreadable: Bool) {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var unreadable = false
        let folders: [URL]
        do { folders = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) } catch {
            if isFailure(error, skipMissing: true) { unreadable = true }
            fallback("modeles_liste_lecture", error, skipMissing: true, filter: filter, report: report)
            folders = []
        }
        let infos = folders.filter { $0.lastPathComponent.hasPrefix(prefix) }.compactMap { folder -> Info? in
            let data: Data
            do { data = try Data(contentsOf: folder.appendingPathComponent(infoFile)) } catch {
                if isFailure(error, skipMissing: true) { unreadable = true }   // fiche absente : cas normal, sans signal
                fallback("modele_fiche_illisible", error, skipMissing: true, filter: filter, report: report)
                return nil
            }
            let info: Info
            do { info = try decoder.decode(Info.self, from: data) } catch {
                if isFailure(error, skipMissing: false) { unreadable = true }   // décodage : jamais une absence
                fallback("modele_fiche_illisible", error, filter: filter, report: report)
                return nil
            }
            return info.id == folder.lastPathComponent ? info : nil
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (infos, unreadable)
    }

    /// Fiche du modèle importé, lue par le reste de l'app comme un modèle officiel (`ModelStore.directory`,
    /// `isInstalled`, `installedSize`). Aucune adresse de téléchargement : `url` reste vide, jamais utilisée.
    public static func spec(_ info: Info, in root: URL, filter: DiagnosticOnceFilter = .shared, report: Report = center) -> ModelSpec {
        let folder = root.appendingPathComponent(info.id, isDirectory: true)
        let listed: [String]
        do { listed = try FileManager.default.contentsOfDirectory(atPath: folder.path) } catch {
            fallback("modele_fichiers_liste", error, filter: filter, report: report)
            listed = []
        }
        let names = listed.filter { !$0.hasPrefix(".") }.sorted()
        return ModelSpec(id: info.id, title: info.name,
                         summary: String(localized: "Modèle importé à la main (\(info.modelType)).", bundle: .main),
                         license: String(localized: "Licence du modèle importé : à vérifier par son propriétaire.", bundle: .main),
                         files: names.map { ModelSpec.File(name: $0, url: folder.appendingPathComponent($0), size: 0, sha256: nil) })
    }

    /// Un identifiant de modèle importé (famille Qwen3.5 tant que `supportedTypes` n'a qu'elle).
    public static func isLocal(_ id: String) -> Bool { id.hasPrefix(prefix) }

    /// Fiches des modèles importés de `store` (E3 : choix du chat, Stockage, pastilles, relevé d'énergie). Lues par des
    /// vues redessinées souvent : gardées en mémoire, relues après un import, une suppression ou un nettoyage.
    public static func specs(store: ModelStore = .shared) -> [ModelSpec] { cached(store.root).specs }

    /// Nom affiché d'un modèle importé, `nil` pour un autre identifiant.
    public static func name(_ id: String, store: ModelStore = .shared) -> String? {
        guard isLocal(id) else { return nil }
        return cached(store.root).infos.first { $0.id == id }?.name
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [URL: (infos: [Info], specs: [ModelSpec])] = [:]

    private static func cached(_ root: URL) -> (infos: [Info], specs: [ModelSpec]) {
        if let hit = cacheLock.withLock({ cache[root] }) { return hit }
        let infos = installed(in: root)
        let value = (infos: infos, specs: infos.map { spec($0, in: root) })
        cacheLock.withLock { cache[root] = value }
        return value
    }

    /// À appeler après tout changement du dossier des modèles importés.
    public static func invalidate(_ root: URL) { cacheLock.withLock { _ = cache.removeValue(forKey: root) } }

    public static func delete(_ id: String, in root: URL) throws {
        guard isLocal(id) else { return }
        let folder = root.appendingPathComponent(id, isDirectory: true)
        defer { invalidate(root) }
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// Préparations laissées par une app tuée pendant un import (au lancement) : une **copie** inachevée est effacée
    /// (l'original est resté à sa place) ; un dossier **déplacé** n'est jamais effacé, il est rendu visible comme
    /// dossier `Modèle-récupéré-…` dans `root` pour que NOxygen59 le retrouve. Renvoie les dossiers récupérés.
    /// `recoverTo` : dossier où rendre un dossier déplacé (l'app y met `Documents/Modèles récupérés`, visible dans Fichiers,
    /// revue R2 E2 C4) ; par défaut `root`.
    @discardableResult
    public static func removeLeftovers(in root: URL, recoverTo: URL? = nil) -> [URL] {
        removeLeftoversReport(in: root, recoverTo: recoverTo).recovered
    }

    /// Comme `removeLeftovers`, avec `incomplete` : vrai si une préparation **déplacée** n'a pas pu être lue ou si un de ses
    /// dossiers n'a pas pu être rendu (vraie erreur) ; ce qui n'a pas été rendu reste dans sa préparation, jamais effacé
    /// (AV-DIAG-009 AV9-02, classe c : l'app affiche un message). Pas de compte : une préparation illisible a un contenu
    /// inconnu. Ni une copie inachevée non effacée (l'original est resté), ni la liste de `Models/`, ni la relecture ou le
    /// retrait final d'une préparation n'activent ce signal.
    public static func removeLeftoversReport(in root: URL, recoverTo: URL? = nil,
                                             report: Report = center) -> (recovered: [URL], incomplete: Bool) {
        let fm = FileManager.default
        var recovered: [URL] = []
        var incomplete = false
        defer { invalidate(root) }
        let stagings: [URL]
        do { stagings = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: []) } catch {
            fallback("modeles_nettoyage_liste", error, skipMissing: true, filter: nil, report: report)
            stagings = []
        }
        for staging in stagings where staging.lastPathComponent.hasPrefix(stagingPrefix) {
            if fm.fileExists(atPath: staging.appendingPathComponent(copyMarker).path) {
                do { try fm.removeItem(at: staging) } catch {
                    fallback("modele_copie_inachevee_non_effacee", error, skipMissing: true, filter: nil, report: report)
                }
                continue
            }
            let movedItems: [URL]
            do { movedItems = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) } catch {
                fallback("modele_recuperation_liste", error, filter: nil, report: report)
                if isFailure(error, skipMissing: false) { incomplete = true }
                movedItems = []
            }
            for moved in movedItems {
                do { try fm.removeItem(at: moved.appendingPathComponent(infoFile)) } catch {
                    fallback("modele_recuperation_fiche_non_effacee", error, skipMissing: true, filter: nil, report: report)
                }
                let destination = recoverTo ?? root
                do { try fm.createDirectory(at: destination, withIntermediateDirectories: true) } catch {
                    fallback("modele_recuperation_dossier", error, filter: nil, report: report)
                }
                // Revue R2 MODLOC E3 (n°10) : nom libre garanti (« -2 », « -3 »…), jamais d'échec silencieux sur un nom pris.
                var target = destination.appendingPathComponent("Modèle-récupéré-" + moved.lastPathComponent, isDirectory: true)
                var rank = 2
                while fm.fileExists(atPath: target.path) {
                    target = destination.appendingPathComponent("Modèle-récupéré-\(moved.lastPathComponent)-\(rank)", isDirectory: true)
                    rank += 1
                }
                do { try fault?("recuperation_deplacement"); try fm.moveItem(at: moved, to: target); recovered.append(target) } catch {
                    fallback("modele_recuperation_deplacement", error, filter: nil, report: report)
                    if isFailure(error, skipMissing: false) { incomplete = true }
                }
            }
            // Effacé seulement s'il est vide : ce qui n'a pas pu être rendu reste tel quel.
            let rest: [String]
            do { rest = try fm.contentsOfDirectory(atPath: staging.path) } catch {
                // Relecture impossible : repli non vide, aucun retrait (comme avant) ; pas un modèle caché à lui seul.
                fallback("modele_preparation_relecture", error, skipMissing: true, filter: nil, report: report)
                rest = ["?"]
            }
            if rest.isEmpty {
                do { try fault?("preparation_vide_retrait"); try fm.removeItem(at: staging) } catch {
                    fallback("modele_preparation_vide_non_effacee", error, skipMissing: true, filter: nil, report: report)
                }
            }
        }
        return (recovered, incomplete)
    }

    /// Message de la section « Modèles importés » (AV-DIAG-009 AV9-02) : trois états distincts, composés à l'affichage.
    /// `action` = retour de la dernière action (import, suppression) ; `cleanup` = résultat du nettoyage du lancement, posé
    /// une seule fois ; `unreadable` = état de la **dernière** lecture de la liste, éteint dès qu'une relecture est saine.
    public struct SectionNotice: Equatable, Sendable {
        public var action: String?
        public private(set) var cleanup: [String] = []
        public private(set) var unreadable = false

        public init() {}

        /// Nouvelle action de l'utilisateur : retour et résultat du nettoyage précédents effacés (comme avant).
        public mutating func startAction() { action = nil; cleanup = [] }

        /// Après une relecture : `cleaned` seulement si le nettoyage vient d'avoir lieu (sinon son résultat est gardé tel quel).
        public mutating func reloaded(cleaned: (recovered: [URL], incomplete: Bool)?, unreadable: Bool) {
            self.unreadable = unreadable
            guard let cleaned else { return }
            cleanup = []
            if !cleaned.recovered.isEmpty {
                cleanup.append(String(localized: "Import interrompu retrouvé : ton dossier est dans Fichiers › Sur mon iPad › Kyōkasho › Modèles récupérés.", bundle: .main))
            }
            if cleaned.incomplete {
                cleanup.append(String(localized: "Un import interrompu n'a pas pu être rendu : ton dossier reste gardé dans l'app, rien n'est effacé. Partage le journal de diagnostic.", bundle: .main))
            }
        }

        /// Texte affiché : retour d'action, résultat du nettoyage, puis avertissement de lecture s'il vaut encore.
        public var text: String? {
            let warning = unreadable
                ? [String(localized: "Un modèle importé n'a pas pu être lu : ses fichiers restent sur l'iPad. Partage le journal de diagnostic.", bundle: .main)]
                : []
            let lines = [action].compactMap { $0 } + cleanup + warning
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }
    }

    static func size(of folder: URL) throws -> Int64 {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
        }
        return total
    }
}

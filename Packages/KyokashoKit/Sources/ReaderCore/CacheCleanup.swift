// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Nettoyage automatique du cache : **choix pur** de ce qui part (demande de NOxygen59 du 24/12/2026). L'app
/// (`CacheCleaner`) relève les fichiers et les efface ; ici, aucune lecture ni écriture.
///
/// Liste fermée : ce qui n'est pas reconnu (dossier, extension, préfixe) reste. Un fichier trop récent ou sans date
/// reste. Le PDF aux pages de même hauteur d'un livre sans hauteur de référence en base reste toujours : lui seul porte
/// l'échelle des annotations déjà posées, et la recalculer pourrait les décaler.
public enum CacheCleanup {
    /// Écart minimal entre deux nettoyages, et âge minimal d'un fichier avant son retrait.
    public static let interval: TimeInterval = 24 * 3600
    /// Un livre pas ouvert depuis ce délai perd ses pages préparées et ses pages nettoyées.
    public static let unusedAfter: TimeInterval = 30 * 24 * 3600
    /// Taille gardée au plus pour les trois dossiers de cache ; au-delà, les livres ouverts il y a le plus longtemps d'abord.
    public static let limit: Int64 = 2 << 30
    /// Derniers livres ouverts, jamais touchés par le plafond.
    public static let keptBooks = 3

    public enum Folder: String, CaseIterable, Sendable {
        case equalized = "Equalized", sharpened = "Sharpened", thumbnails = "Thumbnails"
        /// Racine du dossier temporaire, puis son sous-dossier `Export`.
        case temporary = "tmp", export = "Export"
    }

    public struct Entry: Equatable, Sendable {
        public let folder: Folder
        public let url: URL
        public let bytes: Int64
        /// La plus récente de la date de modification et de la date d'ajout au dossier : une copie garde son ancienne
        /// date de modification et paraîtrait vieille. `nil` si l'une des deux manque : le fichier reste.
        public let date: Date?

        public init(folder: Folder, url: URL, bytes: Int64, date: Date?) {
            self.folder = folder; self.url = url; self.bytes = bytes; self.date = date
        }
        var name: String { url.lastPathComponent }
    }

    /// Livre présent dans la base, corbeille comprise.
    public struct Book: Equatable, Sendable {
        public let lastUse: Date
        public let hasReference: Bool
        /// Affiché ou en onglet.
        public let isOpen: Bool

        public init(lastUse: Date, hasReference: Bool, isOpen: Bool) {
            self.lastUse = lastUse; self.hasReference = hasReference; self.isOpen = isOpen
        }
    }

    public struct Removal: Equatable, Sendable {
        public let entry: Entry
        /// Livre de la base auquel sert ce fichier ; `nil` : fichier temporaire ou livre supprimé.
        public let documentId: String?
    }

    /// Horloge de l'iPad reculée : un nettoyage de trop plutôt que plus jamais.
    public static func isDue(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return last > now || now.timeIntervalSince(last) >= interval
    }

    public static func removals(_ entries: [Entry], books: [String: Book], now: Date = Date()) -> [Removal] {
        func old(_ entry: Entry) -> Bool { entry.date.map { now.timeIntervalSince($0) >= interval } ?? false }
        var removed: [Removal] = []
        var removable: [String: [Entry]] = [:]
        let boxes = Dictionary(entries.filter { $0.folder == .equalized && $0.url.pathExtension == "json" }.map { ($0.name, $0) },
                               uniquingKeysWith: { first, _ in first })
        for entry in entries where old(entry) {
            switch entry.folder {
            case .temporary: if isTemporaryName(entry.name) { removed.append(Removal(entry: entry, documentId: nil)) }
            case .export: if isExportName(entry.name) { removed.append(Removal(entry: entry, documentId: nil)) }
            case .equalized, .sharpened, .thumbnails:
                guard isCacheName(entry) else { continue }
                guard let id = owner(of: entry.name, in: books), let book = books[id] else {
                    removed.append(Removal(entry: entry, documentId: nil)) // Livre supprimé.
                    continue
                }
                switch entry.folder {
                case .sharpened: removable[id, default: []].append(entry)
                // Le `.json` ne part qu'avec son PDF : seul, il dit « rien à égaliser » et évite une relecture complète.
                case .equalized where entry.url.pathExtension == "pdf" && book.hasReference:
                    let pair = boxes[entry.url.deletingPathExtension().appendingPathExtension("json").lastPathComponent]
                    removable[id, default: []] += [entry] + (pair.map { [$0] } ?? [])
                default: break
                }
            }
        }
        let byAge = books.sorted { ($0.value.lastUse, $0.key) < ($1.value.lastUse, $1.key) }
        let latest = Set(byAge.suffix(keptBooks).map(\.key))
        var total = entries.filter { [.equalized, .sharpened, .thumbnails].contains($0.folder) }.reduce(Int64(0)) { $0 + $1.bytes }
            - removed.filter { [.equalized, .sharpened, .thumbnails].contains($0.entry.folder) }.reduce(Int64(0)) { $0 + $1.entry.bytes }
        // Du plus ancien au plus récent : les livres pas ouverts depuis 30 jours passent donc avant le contrôle du plafond.
        for (id, book) in byAge where !book.isOpen {
            guard let files = removable[id] else { continue }
            let unused = now.timeIntervalSince(book.lastUse) >= unusedAfter
            guard unused || (total > limit && !latest.contains(id)) else { continue }
            removed += files.map { Removal(entry: $0, documentId: id) }
            total -= files.reduce(Int64(0)) { $0 + $1.bytes }
        }
        return removed
    }

    /// « Effacer le cache » (bouton) : vrai si ce fichier du dossier `folder` doit rester. `books` à `nil` : base
    /// illisible, donc hauteurs inconnues et toutes les pages préparées restent.
    public static func manualKeeps(_ name: String, folder: String, books: [String: Book]?) -> Bool {
        guard let kind = Folder(rawValue: folder), [.equalized, .sharpened, .thumbnails].contains(kind) else { return false }
        guard let books else { return kind == .equalized }
        guard let id = owner(of: name, in: books), let book = books[id] else { return false }
        return book.isOpen || (kind == .equalized && !book.hasReference)
    }

    /// Livre dont l'identifiant, suivi d'un tiret, commence ce nom (`<id>-<taille>-<date>.pdf`, `<id>-<page>-…`).
    static func owner(of name: String, in books: [String: Book]) -> String? {
        name.indices.lazy.filter { name[$0] == "-" }.map { String(name[..<$0]) }.first { books[$0] != nil }
    }

    private static func isCacheName(_ entry: Entry) -> Bool {
        switch entry.folder {
        case .equalized: return ["pdf", "json"].contains(entry.url.pathExtension)
        case .sharpened: return entry.url.pathExtension == "png"
        case .thumbnails: return entry.url.pathExtension == "jpg"
        case .temporary, .export: return false
        }
    }

    /// Dossiers de travail de l'app, `<préfixe><UUID>`. `BackupApp-` et `KyokashoDiagnosticExport` ont leur propre purge.
    private static let temporaryPrefixes = ["Merge-", "AddPages-", "Images-", "PageEdit-", "ChatExport-", "PackageImport-",
                                            "PackageWrite-", "BackupWrite-", "DictionaryDownload-", "apkg-", "model-",
                                            "partage-lectures-", "partage-markdown-"]

    static func isTemporaryName(_ name: String) -> Bool {
        temporaryPrefixes.contains { name.hasPrefix($0) && UUID(uuidString: String(name.dropFirst($0.count))) != nil }
    }

    /// Un dossier par export de livre, et les deux fichiers fixes de l'export des cartes.
    static func isExportName(_ name: String) -> Bool {
        UUID(uuidString: name) != nil || ["Kyokasho.apkg", "Kyokasho.csv"].contains(name)
    }
}

/// Ce que l'ouverture d'un livre doit annoncer pendant la préparation de ses pages.
public enum ReaderPreparation: Sendable, Equatable {
    case usual, first, reloaded

    /// Hauteur de référence connue mais plus aucun fichier préparé : le cache a été vidé, la bibliothèque restaurée d'une
    /// sauvegarde (sans cache), ou des pages ajoutées ou retirées (nouvel identifiant, référence copiée). Un ancien fichier encore là : le PDF a changé, message habituel.
    public init(hasReference: Bool, hasPreparedFile: Bool) {
        self = hasPreparedFile ? .usual : hasReference ? .reloaded : .first
    }
}

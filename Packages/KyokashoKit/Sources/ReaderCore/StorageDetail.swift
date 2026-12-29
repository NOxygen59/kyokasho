// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Détail de la place prise sur le disque (P-31, demande de NOxygen59 du 12/12/2026) : ce qui occupe un dossier,
/// fichier par fichier, sans compter deux fois ce qui est déjà rangé dans une autre catégorie. Utilisé par
/// Réglages → Stockage ; ici pour être testé sur de vrais dossiers temporaires.
public enum StorageDetail {
    /// Une ligne du détail dépliable (P-31) : un fichier ou un dossier et sa taille réelle.
    public struct Entry: Identifiable, Sendable {
        public var id: URL { url }
        public let url: URL
        public let bytes: Int64
        public let isFolder: Bool
    }

    /// Résultat d'un dépliage : lignes, plus gros d'abord, et `complete == false` si une partie n'a pas pu être lue
    /// (ou si la lecture a été arrêtée) : l'écran le dit au lieu d'afficher une taille fausse en silence.
    public struct Result: Sendable {
        public var entries: [Entry] = []
        public var complete = true
    }

    /// `url` est `root` ou se trouve dessous (frontière de dossier : « Library2 » n'est pas dans « Library »).
    public static func isInside(_ url: URL, _ root: URL) -> Bool {
        let path = url.standardizedFileURL.path, base = root.standardizedFileURL.path
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Exclusions les plus hautes sous `root`, sans doublon : une exclusion rangée dans une autre n'est retirée
    /// qu'une fois (revue Codex 4). Même règle pour le total de « Autres » et pour son détail.
    public static func topmost(_ excluded: [URL], under root: URL) -> [URL] {
        var seen = Set<String>()
        let inside = excluded.filter { isInside($0, root) && seen.insert($0.standardizedFileURL.path).inserted }
        return inside.filter { e in !inside.contains { $0.standardizedFileURL.path != e.standardizedFileURL.path && isInside(e, $0) } }
    }

    /// Taille d'un fichier ou d'un dossier, en disant si tout a pu être lu. S'arrête si la tâche est annulée.
    /// Un élément disparu pendant la mesure n'est pas une erreur ; une permission ou une E/S en est une.
    /// Les branches `excluding` ne sont pas parcourues du tout (revue Codex 4, passage 2) : leurs erreurs et leurs
    /// changements ne touchent pas la mesure.
    public static func measure(_ url: URL, excluding excluded: [URL] = []) -> (bytes: Int64, complete: Bool) {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        func bytes(_ v: URLResourceValues) -> Int64 { Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0) }
        do {
            let v = try url.resourceValues(forKeys: Set(keys))
            if v.isRegularFile == true { return (bytes(v), true) }
        } catch {
            return (0, DiagnosticFileError.isMissing(error))
        }
        var complete = true
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) { _, error in
            if !DiagnosticFileError.isMissing(error) { complete = false }
            return true
        }
        guard let e else { return (0, false) }
        var total: Int64 = 0
        for case let file as URL in e {
            if Task.isCancelled { return (total, false) }
            if excluded.contains(where: { isInside(file, $0) }) {
                e.skipDescendants()
                continue
            }
            do {
                let v = try file.resourceValues(forKeys: Set(keys))
                if v.isRegularFile == true { total += bytes(v) }
            } catch {
                if !DiagnosticFileError.isMissing(error) { complete = false }
            }
        }
        return (total, complete)
    }

    /// Contenu direct de `urls` (une racine peut être un fichier, comme la base SQLite : il donne sa propre ligne),
    /// sans ce qui est compté ailleurs (`excluded`). Hors du fil principal ; annulable.
    public static func entries(in urls: [URL], excluding excluded: [URL]) -> Result {
        let fm = FileManager.default
        var detail = Result()
        func add(_ url: URL) {
            guard !excluded.contains(where: { isInside(url, $0) }) else { return }
            let isFolder: Bool
            do { isFolder = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true } catch {
                if !DiagnosticFileError.isMissing(error) { detail.complete = false }
                return
            }
            let (bytes, complete) = measure(url, excluding: topmost(excluded, under: url))
            if !complete { detail.complete = false }
            if bytes > 0 { detail.entries.append(Entry(url: url, bytes: bytes, isFolder: isFolder)) }
        }
        for root in urls {
            if Task.isCancelled { detail.complete = false; break }
            let isFolder: Bool
            do { isFolder = try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true } catch {
                if !DiagnosticFileError.isMissing(error) { detail.complete = false }
                continue
            }
            guard isFolder else { add(root); continue }
            do {
                for child in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) {
                    if Task.isCancelled { detail.complete = false; break }
                    add(child)
                }
            } catch {
                if !DiagnosticFileError.isMissing(error) { detail.complete = false }
            }
        }
        detail.entries.sort { $0.bytes > $1.bytes }
        return detail
    }
}

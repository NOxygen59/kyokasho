// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Fichiers que l'utilisateur garde après un export (fenêtre « Exporter ») : une copie dans le dossier de l'app, visible dans Fichiers.
///
/// Rien n'y est jamais remplacé ni effacé par l'app. Ce dossier n'est pas dans la bibliothèque : une sauvegarde ne le prend pas.
public enum ExportFolder {
    /// Copie `files` dans `folder`, créé au besoin ; un nom déjà pris reçoit un numéro. Une copie qui échoue retire celles de cet appel.
    @discardableResult
    public static func keep(_ files: [URL], in folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var kept: [URL] = []
        do {
            for file in files {
                let copy = freeURL(for: file.lastPathComponent, in: folder)
                kept.append(copy)
                try FileManager.default.copyItem(at: file, to: copy)
            }
        } catch {
            for copy in kept { try? FileManager.default.removeItem(at: copy) }
            throw error
        }
        return kept
    }

    private static func freeURL(for name: String, in folder: URL) -> URL {
        let file = folder.appendingPathComponent(name)
        var free = file, number = 2
        while FileManager.default.fileExists(atPath: free.path) {
            let base = file.deletingPathExtension().lastPathComponent, type = file.pathExtension
            free = folder.appendingPathComponent("\(base) \(number)" + (type.isEmpty ? "" : ".\(type)"))
            number += 1
        }
        return free
    }
}

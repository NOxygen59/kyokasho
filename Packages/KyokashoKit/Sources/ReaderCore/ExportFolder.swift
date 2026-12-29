// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Fichiers que l'utilisateur garde après un export (fenêtre « Exporter ») : une copie dans le dossier de l'app, visible dans Fichiers.
///
/// Rien n'y est jamais remplacé ni effacé par l'app. Ce dossier n'est pas dans la bibliothèque : une sauvegarde ne le prend pas.
public enum ExportFolder {
    /// Copie `files` dans `folder`, créé au besoin ; un nom déjà pris reçoit un numéro. Tout est copié à côté, puis déplacé d'un coup :
    /// une copie interrompue ne laisse rien à moitié, et un fichier arrivé entre-temps sous le même nom n'est jamais touché.
    @discardableResult
    public static func keep(_ files: [URL], in folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("garder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) } // reste, sinon, dans les fichiers temporaires qu'iPadOS efface
        let copies = files.indices.map { staging.appendingPathComponent("\($0)") }
        for (file, copy) in zip(files, copies) { try FileManager.default.copyItem(at: file, to: copy) }
        var kept: [URL] = []
        do {
            for (file, copy) in zip(files, copies) { kept.append(try move(copy, named: file.lastPathComponent, to: folder)) }
        } catch {
            for copy in kept { try? FileManager.default.removeItem(at: copy) }
            throw error
        }
        return kept
    }

    private static func move(_ copy: URL, named name: String, to folder: URL) throws -> URL {
        while true {
            let free = freeURL(for: name, in: folder)
            do {
                try FileManager.default.moveItem(at: copy, to: free)
                return free
            } catch CocoaError.fileWriteFileExists {} // nom pris à l'instant : le suivant
        }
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

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Toutes les lectures d'un modèle pour un document, en un seul fichier texte (aide au diagnostic).
public enum AIReadingExport {
    public struct Page: Equatable, Sendable {
        public let label: String
        public let text: String

        public init(label: String, text: String) {
            self.label = label
            self.text = text
        }
    }

    public static func text(title: String, reader: String, totalPages: Int, pages: [Page]) -> String {
        var lines = ["Kyōkasho : lectures \(reader)", "Document : \(title)", "Pages lues : \(pages.count) sur \(totalPages)"]
        for page in pages {
            lines += ["", "=== Page \(page.label) ===", page.text.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Dossier temporaire neuf (non créé), propre à une préparation : son appelant l'efface après un abandon (P-28 E1).
    public static func newFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("partage-lectures-" + UUID().uuidString, isDirectory: true)
    }

    /// Écrit dans un dossier temporaire propre à ce partage, comme `MarkdownShareFile`.
    public static func write(_ text: String, title: String, reader: String,
                             in folder: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let directory = folder.appendingPathComponent("partage-lectures-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = (MarkdownShareFile.fileName(for: title) as NSString).deletingPathExtension
        let url = directory.appendingPathComponent("\(base) - lectures \(reader).txt")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}

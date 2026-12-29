// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Ce que la recherche des points a donné dans un livre, gardé sur le disque : un livre qui n'a pas changé n'est pas relu. Tout se
/// retrouve depuis les livres : un fichier perdu ou abîmé fait relire son livre, rien de plus.
public struct BookMatches: Codable, Sendable {
    public struct Page: Codable, Sendable {
        /// Empreinte du texte lu, et ce qu'il contient.
        public let text: String, matches: [GrammarBook.Match]
        public init(text: String, matches: [GrammarBook.Match]) { (self.text, self.matches) = (text, matches) }
    }

    /// Façon de chercher : une autre ne vaut plus rien.
    public let rules: String
    /// État du livre quand il a été lu en entier ; `nil` : lecture pas finie.
    public var stamp: String?
    public var pages: [Int: Page]

    public init(rules: String, stamp: String? = nil, pages: [Int: Page] = [:]) { (self.rules, self.stamp, self.pages) = (rules, stamp, pages) }

    public func save(_ id: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(id + ".json"), options: .atomic)
    }

    /// Les livres lus en entier dans leur état actuel.
    public static func current(_ books: [String: BookMatches], stamps: [String: String]) -> [String: BookMatches] {
        books.filter { id, book in book.stamp.map { $0 == stamps[id] } ?? false }
    }

    /// Les livres déjà lus de cette façon. Les fichiers qui ne servent plus sont effacés.
    public static func saved(in folder: URL, books: Set<String>, rules: String) -> [String: BookMatches] {
        var out: [String: BookMatches] = [:]
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let id = file.deletingPathExtension().lastPathComponent
            if books.contains(id), let book = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(Self.self, from: $0) }), book.rules == rules {
                out[id] = book
            } else { try? FileManager.default.removeItem(at: file) }
        }
        return out
    }
}

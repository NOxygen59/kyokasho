// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Fichier JSON tenu par l'utilisateur (lexique personnel). Invariant : un fichier présent mais illisible n'est jamais
/// remplacé avant d'avoir été copié à côté.
public final class KeptJSONFile<Value: Codable> {
    public let url: URL
    /// Le fichier en place n'a pas pu être lu : à copier avant la prochaine écriture.
    private var unread = false

    public init(url: URL) { self.url = url }

    /// `nil` : pas de fichier. Lève si le fichier existe mais ne se lit pas.
    public func load() throws -> Value? {
        do {
            let value = try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
            unread = false
            return value
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            unread = true
            throw error
        }
    }

    public func save(_ value: Value, at date: Date = Date()) throws {
        let data = try JSONEncoder().encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if unread {
            let name = url.deletingPathExtension().lastPathComponent + "-illisible-\(Int(date.timeIntervalSince1970))"
            try FileManager.default.copyItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name + ".json"))
            unread = false
        }
        try data.write(to: url, options: .atomic)
    }
}

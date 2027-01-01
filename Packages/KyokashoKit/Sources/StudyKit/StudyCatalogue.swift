// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB

/// Les listes toutes faites (JLPT, thèmes, façons de parler…), livrées avec le paquet privé seulement. Base en lecture seule : rien n'y est
/// écrit, et une nouvelle version la remplace en entier.
public struct StudyCatalogue: Sendable {
    public struct List: Identifiable, Hashable, Sendable {
        public let id: Int64
        /// `section` : nom stable de sa famille (« domaines ») ; `family` : le même, écrit pour lui.
        public let section: String, family: String, name: String, level: String, count: Int
        /// Les numéros changent d'une version à l'autre, pas ces noms.
        public var key: String { section + "/" + name }
    }

    /// Juste de quoi trier, filtrer et compter une liste entière.
    public struct Mark: Identifiable, Hashable, Sendable {
        public let id: Int
        public let word: String, reading: String, level: String, isKanji: Bool
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: Int
        public let word: String, reading: String
        /// Remplacé par celui des dictionnaires de l'iPad quand la liste ne l'a pas.
        public var french: String
        public let english: String, level: String
        public let isKanji: Bool, isWord: Bool
        /// Le sens est celui de cette liste (白, un plat), pas le sens courant du mot.
        public let hasOwnSense: Bool
        public var meaning: String { french.isEmpty ? english : french }
    }

    private let queue: DatabaseQueue

    public init(url: URL) throws {
        var configuration = Configuration()
        configuration.readonly = true
        queue = try DatabaseQueue(path: url.path, configuration: configuration)
    }

    /// Les répertoires (« tous les mots ») ne s'apprennent pas comme une liste : laissés de côté.
    public func lists() throws -> [List] {
        try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT l.id, a.section, a.nom_fr AS famille, l.nom_fr, l.niveau, l.nombre
                FROM listes l JOIN axes a ON a.id = l.axe WHERE l.filtre = 0 ORDER BY a.ordre, l.ordre
                """).map { List(id: $0["id"], section: $0["section"], family: $0["famille"], name: $0["nom_fr"], level: $0["niveau"] ?? "", count: $0["nombre"]) }
        }
    }

    public func marks(_ list: List) throws -> [Mark] {
        try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT ordre, type, ecriture, lecture, niveau FROM affichage WHERE liste = ? ORDER BY ordre", arguments: [list.id])
                .map { Mark(id: $0["ordre"], word: $0["ecriture"], reading: $0["lecture"] ?? "", level: $0["niveau"] ?? "", isKanji: $0["type"] == "kanji") }
        }
    }

    public func entries(_ list: List, _ ids: [Int]) throws -> [Entry] {
        try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT a.ordre, a.type, a.ecriture, a.lecture, a.sens_fr, a.sens_en, a.niveau, e.en IS NOT NULL AS propre
                FROM affichage a JOIN elements e ON e.liste = a.liste AND e.ordre = a.ordre
                WHERE a.liste = ? AND a.ordre IN (\(Array(repeating: "?", count: ids.count).joined(separator: ","))) ORDER BY a.ordre
                """, arguments: StatementArguments([list.id] + ids.map(Int64.init)))
                .map { row in
                    let type: String = row["type"]
                    return Entry(id: row["ordre"], word: row["ecriture"], reading: row["lecture"] ?? "", french: row["sens_fr"] ?? "", english: row["sens_en"] ?? "",
                                 level: row["niveau"] ?? "", isKanji: type == "kanji", isWord: type == "mot", hasOwnSense: row["propre"])
                }
        }
    }
}

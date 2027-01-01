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
        public let word: String, reading: String, level: String, isKanji: Bool, isGrammar: Bool
        /// Le sens anglais propre à cette liste (白, un plat), vide pour le sens courant.
        public let ownSense: String

        public init(id: Int, word: String, reading: String, level: String = "", isKanji: Bool = false, isGrammar: Bool = false, ownSense: String = "") {
            (self.id, self.word, self.reading, self.level, self.isKanji, self.isGrammar, self.ownSense) = (id, word, reading, level, isKanji, isGrammar, ownSense)
        }
        /// Ce qui distingue sa carte de celle du mot écrit pareil : un sens à part, ou une tournure (あの, le démonstratif, n'est pas le mot « là-bas »).
        public var cardSense: String { ownSense.isEmpty && isGrammar ? "grammaire" : ownSense }
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: Int
        public let word: String, reading: String
        /// Remplacé par celui des dictionnaires de l'iPad quand la liste ne l'a pas.
        public var french: String
        public let english: String, level: String
        public let isKanji: Bool, isWord: Bool, isGrammar: Bool
        /// Le sens est celui de cette liste (白, un plat), pas le sens courant du mot.
        public let hasOwnSense: Bool
        public var meaning: String { french.isEmpty ? english : french }

        public init(id: Int, word: String, reading: String, french: String, english: String = "", level: String = "", isKanji: Bool = false, isWord: Bool = true, isGrammar: Bool = false, hasOwnSense: Bool = false) {
            (self.id, self.word, self.reading, self.french, self.english, self.level) = (id, word, reading, french, english, level)
            (self.isKanji, self.isWord, self.isGrammar, self.hasOwnSense) = (isKanji, isWord, isGrammar, hasOwnSense)
        }
    }

    /// Un texte et les lectures à poser au-dessus. Écrit « {教室|きょうしつ}で » dans la base.
    public struct RubyText: Hashable, Sendable {
        public let text: String, rubies: [ReadingCheck.Ruby]

        init(_ marked: String) {
            var text = "", rubies: [ReadingCheck.Ruby] = [], rest = Substring(marked)
            while let open = rest.firstIndex(of: "{"), let bar = rest[open...].firstIndex(of: "|"), let close = rest[bar...].firstIndex(of: "}") {
                text += rest[..<open]
                let start = text.count
                text += rest[rest.index(after: open)..<bar]
                rubies.append(ReadingCheck.Ruby(start: start, end: text.count, reading: String(rest[rest.index(after: bar)..<close])))
                rest = rest[rest.index(after: close)...]
            }
            (self.text, self.rubies) = (text + rest, rubies)
        }
    }

    /// Une leçon toute faite : un texte ou une conversation, ses mots, ses questions.
    public struct Lesson: Sendable {
        /// `french` vide : pas de traduction pour cette phrase.
        public struct Line: Sendable { public let japanese: RubyText, french: String }
        /// Phrase modèle (〜はどこですか), son anglais et ses exemples.
        public struct Model: Sendable { public let pattern: String, english: String, examples: [String] }
        public struct Question: Sendable { public let asked: RubyText, choices: [RubyText], answer: Int, explanation: String }

        public let title: RubyText, lines: [Line]
        /// Le français du texte entier, quand il ne se découpe pas phrase par phrase.
        public let french: String
        /// Le texte en anglais.
        public let english: String
        public let words: [Entry], models: [Model], questions: [Question]
    }

    private struct StoredLesson: Decodable {
        struct Question: Decodable { let question: String, reponses: [String], bonne: Int, explication: String }
        struct Model: Decodable {
            let pattern: String, english: String, examples: [String]
            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                (pattern, english, examples) = (try values.decode(String.self), try values.decode(String.self), try values.decode([String].self))
            }
        }
        let titre: String, francais: String, explication: String, lignes: [[String]], mots: [[String]], modeles: [Model], questions: [Question]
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
            try Row.fetchAll(db, sql: """
                SELECT a.ordre, a.type, a.ecriture, a.lecture, a.niveau, e.en FROM affichage a JOIN elements e ON e.liste = a.liste AND e.ordre = a.ordre
                WHERE a.liste = ? ORDER BY a.ordre
                """, arguments: [list.id])
                .map { Mark(id: $0["ordre"], word: $0["ecriture"], reading: $0["lecture"] ?? "", level: $0["niveau"] ?? "", isKanji: $0["type"] == "kanji", isGrammar: $0["type"] == "grammaire", ownSense: $0["en"] ?? "") }
        }
    }

    /// Où sont ces écritures, par liste : la progression de toutes les listes se lit en une fois.
    public func marks(of words: Set<String>) throws -> [Int64: [Mark]] {
        guard !words.isEmpty else { return [:] }
        return try queue.read { db in
            var found: [Int64: [Mark]] = [:]
            let rows = try Row.fetchCursor(db, sql: """
                SELECT a.liste, a.ordre, a.type, a.ecriture, a.lecture, a.niveau, e.en FROM affichage a JOIN elements e ON e.liste = a.liste AND e.ordre = a.ordre
                JOIN listes l ON l.id = a.liste WHERE l.filtre = 0
                """)
            while let row = try rows.next() {
                let word: String = row["ecriture"]
                guard words.contains(word) else { continue }
                found[row["liste"], default: []].append(Mark(id: row["ordre"], word: word, reading: row["lecture"] ?? "", level: row["niveau"] ?? "",
                                                             isKanji: row["type"] == "kanji", isGrammar: row["type"] == "grammaire", ownSense: row["en"] ?? ""))
            }
            return found
        }
    }

    /// Ce que les listes montrent pour un texte cherché : le mot exact, puis ce qui commence par lui, puis le plus court. Une ligne par carte.
    public func search(_ text: String, limit: Int = 40) throws -> [Entry] {
        let escaped = ["!", "%", "_"].reduce(text) { $0.replacingOccurrences(of: $1, with: "!" + $1) }
        let found = try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT min(e.rowid) AS ordre, a.type, a.ecriture, a.lecture, a.sens_fr, a.sens_en, a.niveau, e.en IS NOT NULL AS propre
                FROM affichage a JOIN elements e ON e.liste = a.liste AND e.ordre = a.ordre JOIN listes l ON l.id = a.liste
                WHERE l.filtre = 0 AND a.type <> 'leçon' AND (a.ecriture LIKE :any ESCAPE '!' OR a.lecture LIKE :any ESCAPE '!' OR a.sens_fr LIKE :any ESCAPE '!' OR a.sens_en LIKE :any ESCAPE '!')
                GROUP BY a.type, a.ecriture, a.lecture, e.en
                ORDER BY a.ecriture = :text OR a.lecture = :text DESC, propre, a.sens_fr LIKE :start ESCAPE '!' DESC, coalesce(a.niveau, '') DESC, length(a.ecriture), ordre LIMIT 400
                """, arguments: ["text": text, "start": escaped + "%", "any": "%" + escaped + "%"])
        }.map(Self.entry)
        var ranked: [[Entry]] = [[], []], seen: Set<[String]> = []
        for entry in found where seen.insert([entry.word, entry.reading, entry.isKanji ? "k" : entry.isGrammar ? "g" : "", entry.hasOwnSense ? entry.english : ""]).inserted {
            if let rank = StudySearch.rank(text, in: [entry.word, entry.reading, entry.french, entry.english]) { ranked[rank].append(entry) }
        }
        return Array((ranked[0] + ranked[1]).prefix(limit))
    }

    private static func entry(_ row: Row) -> Entry {
        let type: String = row["type"]
        return Entry(id: row["ordre"], word: row["ecriture"], reading: row["lecture"] ?? "", french: row["sens_fr"] ?? "", english: row["sens_en"] ?? "",
                     level: row["niveau"] ?? "", isKanji: type == "kanji", isWord: type == "mot", isGrammar: type == "grammaire", hasOwnSense: row["propre"])
    }

    public func lesson(_ list: List, _ id: Int) throws -> Lesson? {
        guard let json = try queue.read({ db in
            try String.fetchOne(db, sql: "SELECT contenu FROM lecons JOIN elements USING (fiche) WHERE liste = ? AND ordre = ?", arguments: [list.id, id])
        }) else { return nil }
        let stored = try JSONDecoder().decode(StoredLesson.self, from: Data(json.utf8))
        return Lesson(title: RubyText(stored.titre), lines: stored.lignes.map { Lesson.Line(japanese: RubyText($0[0]), french: $0[1]) }, french: stored.francais, english: stored.explication,
                      words: stored.mots.enumerated().map { Entry(id: $0.offset, word: $0.element[0], reading: $0.element[1], french: $0.element[2], english: "", level: "",
                                                                  isKanji: false, isWord: true, hasOwnSense: false) },
                      models: stored.modeles.map { Lesson.Model(pattern: $0.pattern, english: $0.english, examples: $0.examples) },
                      questions: stored.questions.map { Lesson.Question(asked: RubyText($0.question), choices: $0.reponses.map(RubyText.init), answer: $0.bonne, explanation: $0.explication) })
    }

    public func entries(_ list: List, _ ids: [Int]) throws -> [Entry] {
        try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT a.ordre, a.type, a.ecriture, a.lecture, a.sens_fr, a.sens_en, a.niveau, e.en IS NOT NULL AS propre
                FROM affichage a JOIN elements e ON e.liste = a.liste AND e.ordre = a.ordre
                WHERE a.liste = ? AND a.ordre IN (\(Array(repeating: "?", count: ids.count).joined(separator: ","))) ORDER BY a.ordre
                """, arguments: StatementArguments([list.id] + ids.map(Int64.init)))
                .map(Self.entry)
        }
    }
}

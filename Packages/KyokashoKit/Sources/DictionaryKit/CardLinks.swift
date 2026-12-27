// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import YomitanKit

/// Ce qui relie une fiche au reste (maquette du 27/12/2026) : les kanji d'un mot et leur lecture dedans, ses mots proches ; les
/// composants d'un kanji, un mot pour chacune de ses lectures, les mots qui le contiennent.
///
/// Lit la base : à appeler hors du fil principal. Un dictionnaire qui donne du français passe toujours avant les autres.
public struct CardLinks: Sendable {
    public struct Word: Hashable, Sendable {
        public let expression: String, reading: String
        let gloss: String
        /// Contraire plutôt que voisin.
        var isOpposite = false
    }

    public struct Kanji: Equatable, Sendable {
        let character: String
        /// Tel qu'il est dessiné : ⻏ pour 邑.
        let shown: String
        /// Dans le mot ; vide pour un composant, ou quand le partage de la lecture n'est pas sûr.
        var reading = ""
        /// Vide : aucun dictionnaire de kanji ne le connaît, sa fiche n'aurait rien à dire.
        let meaning: String
    }

    public struct WordLinks: Equatable, Sendable {
        var kanji: [Kanji] = [], near: [Word] = []
    }

    public struct KanjiLinks: Equatable, Sendable {
        struct Reading: Equatable, Sendable { let label: String, isOn: Bool, word: Word? }
        var strokes: [String] = [], parts: [Kanji] = [], readings: [Reading] = []
        public var words: [Word] = []
    }

    /// Mots proposés sous un kanji.
    static let wordLimit = 40
    private let database: DictionaryDatabase
    /// Français d'abord, puis l'ordre des Réglages.
    private let kanjiIds: [Int64], wordIds: [Int64]

    /// - Parameter dictionaries: ceux que l'utilisateur consulte (ni désactivés, ni exclus de son profil).
    public init(database: DictionaryDatabase, dictionaries: [DictionaryInfo]) {
        self.database = database
        func rank(_ info: DictionaryInfo) -> (Int, Int) { (EnglishSenses.isFrench(title: info.title) ? 0 : 1, info.priority) }
        let ordered = dictionaries.filter(\.enabled).sorted { rank($0) < rank($1) }
        kanjiIds = ordered.filter { $0.kanjiCount > 0 }.compactMap(\.id)
        // Ni mots français du dictionnaire français → français, ni noms de personnes et de lieux.
        wordIds = ordered.filter { $0.termCount > 0 && !FrenchLookup.isFrenchMonolingual(title: $0.title)
            && DictionaryCatalog.entry(forInstalledTitle: $0.title)?.role != .names }.compactMap(\.id)
    }

    // MARK: Mot

    public func links(of term: TermResult) throws -> WordLinks {
        var characters: [String] = []
        for character in term.expression where JapaneseText.isKanji(character) && !characters.contains(String(character)) { characters.append(String(character)) }
        let known = try entries(characters)
        let pieces = KanjiReadings.pieces(of: term.expression, reading: term.reading, known: known.mapValues(\.readings))
        let kanji = characters.map { character in
            Kanji(character: character, shown: character, reading: pieces.first { $0.kanji == character }?.reading ?? "", meaning: known[character]?.meaning ?? "")
        }
        return WordLinks(kanji: kanji, near: try near(term))
    }

    /// Renvois de Jitendex (« See also », « Antonym »), avec leur sens français quand un dictionnaire le donne.
    private func near(_ term: TermResult) throws -> [Word] {
        var found: [Word] = []
        for node in term.definitions.flatMap({ WordExamples.search($0.glossaryJSON, for: ["xref", "antonym"]) }) {
            guard let (expression, reading) = Self.target(node), expression != term.expression, !found.contains(where: { $0.expression == expression }) else { continue }
            let gloss = WordExamples.search(WordExamples.json(node), for: ["xref-glossary", "antonym-glossary"]).first.map(WordExamples.plain) ?? ""
            found.append(Word(expression: expression, reading: reading, gloss: gloss, isOpposite: WordExamples.name(node) == "antonym"))
        }
        found = Array(found.prefix(8))
        let rows = try database.terms(matching: found.map(\.expression), dictionaryIds: Set(wordIds))
        return found.map { word in
            let same = rows.filter { $0.expression == word.expression && (word.reading.isEmpty || $0.reading == word.reading) }
            guard let best = same.min(by: { order($0) < order($1) }) else { return word }
            return Word(expression: word.expression, reading: best.reading, gloss: Self.gloss(best.glossary), isOpposite: word.isOpposite)
        }
    }

    /// Mot visé par un lien interne : `?query=相撲部屋&primary_reading=すもうべや`.
    private static func target(_ node: Any) -> (String, String)? {
        if let list = node as? [Any] { return list.lazy.compactMap(target).first }
        guard let object = node as? [String: Any] else { return nil }
        if let href = object["href"] as? String, href.hasPrefix("?"), let items = URLComponents(string: "x://x" + href)?.queryItems,
           let query = items.first(where: { $0.name == "query" })?.value, !query.isEmpty {
            return (query, items.first { $0.name == "primary_reading" }?.value ?? "")
        }
        return target(object["content"] ?? [])
    }

    // MARK: Kanji

    public func links(of kanji: KanjiResult, drawing: KanjiDrawings.Drawing?) throws -> KanjiLinks {
        let candidates = try words(with: kanji.character)
        let known = try entries(candidates.flatMap { $0.expression.filter(JapaneseText.isKanji).map(String.init) } + (drawing?.parts.map(\.kanji) ?? []))
        var words: [String: Word] = [:]
        for word in candidates {
            for piece in KanjiReadings.pieces(of: word.expression, reading: word.reading, known: known.mapValues(\.readings)) where piece.kanji == kanji.character {
                if let label = piece.label, words[label] == nil { words[label] = word }
            }
        }
        var labels: Set<String> = []
        let readings = (kanji.entries.flatMap(\.onyomi).map { ($0, true) } + kanji.entries.flatMap(\.kunyomi).map { ($0, false) })
            .filter { labels.insert($0.0).inserted }.map { KanjiLinks.Reading(label: $0.0, isOn: $0.1, word: words[$0.0]) }
        return KanjiLinks(strokes: drawing?.strokes ?? [],
                          parts: drawing?.parts.map { Kanji(character: $0.kanji, shown: $0.shown, meaning: known[$0.kanji]?.meaning ?? "") } ?? [],
                          readings: readings, words: Array(candidates.prefix(Self.wordLimit)))
    }

    /// Les plus courants d'abord. Le dictionnaire suivant n'est lu que si les précédents en ont trop peu.
    private func words(with character: String) throws -> [Word] {
        var found: [Word] = [], seen: Set<String> = []
        for id in wordIds where found.count < 8 {
            try Task.checkCancellation()
            // « news3k » : parmi les 3 000 mots les plus lus dans la presse ; départage des scores égaux.
            func press(_ row: TermRow) -> Int { row.termTags.split(separator: " ").compactMap { $0.hasPrefix("news") ? Int($0.dropFirst(4).dropLast()) : nil }.min() ?? 99 }
            let rows = try database.words(containing: character, dictionaryId: id, limit: 120).map { (row: $0, press: press($0)) }
                .sorted { ($1.row.score, $0.press, $0.row.id) < ($0.row.score, $1.press, $1.row.id) }
            for (row, _) in rows where seen.insert(row.expression + "|" + row.reading).inserted {
                found.append(Word(expression: row.expression, reading: row.reading, gloss: Self.gloss(row.glossary)))
            }
        }
        return found
    }

    // MARK: Base

    private struct Entry { let meaning: String, readings: [String] }

    private func entries(_ characters: [String]) throws -> [String: Entry] {
        var found: [String: Entry] = [:]
        for character in Set(characters) {
            let rows = try database.kanji(character, dictionaryIds: Set(kanjiIds)).sorted { rank($0.dictionaryId, kanjiIds) < rank($1.dictionaryId, kanjiIds) }
            guard !rows.isEmpty else { continue }
            found[character] = Entry(meaning: rows.first { !$0.meanings.isEmpty }?.meanings.prefix(2).joined(separator: ", ") ?? "",
                                     readings: rows.flatMap { ($0.onyomi + " " + $0.kunyomi).split(separator: " ").map(String.init) })
        }
        return found
    }

    private func order(_ row: TermRow) -> (Int, Int) { (rank(row.dictionaryId, wordIds), -row.score) }
    private func rank(_ id: Int64, _ ids: [Int64]) -> Int { ids.firstIndex(of: id) ?? .max }

    /// Trois sens au plus, sur une ligne.
    private static func gloss(_ json: String) -> String { String(JapaneseExplanation.senses(json).prefix(3).joined(separator: ", ").prefix(80)) }
}

/// Phrase d'un livre où le mot a été lu.
public struct BookQuote: Equatable, Sendable {
    public let text: String
    /// Mot lu, conjugué ou non.
    public let mark: Range<String.Index>
    /// « Intérieur · p. 14 ».
    public let place: String
    /// « Ouvrir la p. 14 » ; `nil` : le livre ne peut pas s'ouvrir d'ici.
    public let open: String?

    public init(text: String, mark: Range<String.Index>, place: String, open: String?) {
        (self.text, self.mark, self.place, self.open) = (text, mark, place, open)
    }
}

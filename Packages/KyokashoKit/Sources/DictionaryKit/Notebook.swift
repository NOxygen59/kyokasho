// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB
import YomitanKit

/// Place d'une lecture dans l'ordre des dictionnaires japonais (五十音) : てんき, でんき, てんけん. Sons voisins (濁点, petits kana,
/// katakana) d'abord confondus, puis départagés ; « ー » vaut la voyelle qui le précède (コーヒー se range à こおひい).
struct KanaOrder: Comparable, Sendable {
    /// Dix kana par nombre, 6 bits chacun.
    let head: UInt64, tail: UInt64
    /// Ce que `head` et `tail` confondent : 3 bits par kana.
    let marks: UInt64

    static func < (a: KanaOrder, b: KanaOrder) -> Bool { (a.head, a.tail, a.marks) < (b.head, b.tail, b.marks) }

    static let kana = Array("あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわゐゑをん")
    /// Rang (à partir de 1) et marque de chaque hiragana, de ぁ (U+3041) à ゖ (U+3096).
    private static let table: [(rank: UInt64, mark: UInt64)] = (0x3041...0x3096).map { code in
        let parts = Array(String(UnicodeScalar(code)!).decomposedStringWithCanonicalMapping.unicodeScalars)
        let small = Array("ぁぃぅぇぉっゃゅょゎゕゖ").firstIndex(of: Character(parts[0]))
        let base = small.map { Array("あいうえおつやゆよわかけ")[$0] } ?? Character(parts[0])
        let mark: UInt64 = parts.count > 1 ? (parts[1].value == 0x3099 ? 2 : 3) : small == nil ? 0 : 1
        return (UInt64(kana.firstIndex(of: base)! + 1), mark)
    }
    /// Voyelle de chaque rang (1 à 5 : あいうえお), 0 pour ん.
    private static let vowel: [UInt64] = [0] + kana.indices.map { index in
        switch index {
        case 0..<35: return UInt64(index % 5 + 1)
        case 35..<38: return [1, 3, 5][index - 35]
        case 38..<43: return UInt64(index - 38 + 1)
        default: return [1, 2, 4, 5, 0][index - 43]
        }
    }

    /// `nil` : pas une lecture en kana (forme cherchée seulement, mot français…), sans place dans le cahier.
    init?(_ reading: String) {
        var head: UInt64 = 0, tail: UInt64 = 0, marks: UInt64 = 0, count = 0, last: UInt64 = 0
        for scalar in reading.unicodeScalars {
            var code = Int(scalar.value), rank: UInt64 = 0, mark: UInt64 = 0
            if code == 0x30FC {
                rank = Self.vowel[Int(last)]; mark = 7
            } else {
                let katakana = (0x30A1...0x30F6).contains(code)
                if katakana { code -= 0x60 }
                if (0x3041...0x3096).contains(code) {
                    (rank, mark) = Self.table[code - 0x3041]
                    if katakana { mark += 4 }
                } else if (0x3400...0x9FFF).contains(code) || code == 0x3005 || (0xF900...0xFAFF).contains(code) || code >= 0x20000 {
                    return nil
                }
            }
            guard rank > 0 else { continue }
            last = rank
            // shortcut: au-delà de 20 kana, deux lectures de même début se suivent sans ordre entre elles.
            if count < 10 { head |= rank << UInt64(54 - 6 * count) } else if count < 20 { tail |= rank << UInt64(54 - 6 * (count - 10)) }
            if count < 20 { marks |= min(mark, 7) << UInt64(57 - 3 * count) }
            count += 1
        }
        guard count > 0 else { return nil }
        self.head = head; self.tail = tail; self.marks = marks
    }

    /// Premier kana, sans marque : lettre affichée pendant qu'on fait glisser la barre.
    var first: Character { Self.kana[Int(head >> 54) - 1] }

    /// Intercalaire du premier kana, de あ (0) à わ (9).
    var tab: Int {
        switch Int(head >> 54) - 1 {
        case let index where index < 35: return index / 5
        case ..<38: return 7
        case ..<43: return 8
        default: return 9
        }
    }
}

/// Tous les mots des dictionnaires actifs dans l'ordre du cahier. Ne garde que des nombres (une vingtaine de Mo pour 430 000
/// mots) : le contenu d'une page se lit quand on l'ouvre (`DictionaryDatabase.notebookWords`).
public struct NotebookIndex: Sendable {
    private struct Place {
        let order: KanaOrder, hash: UInt64, written: UInt64
        /// Ses entrées dans `rows`.
        let start: Int32, count: Int32
    }

    private let places: [Place]
    private let rows: [Int64]
    /// Rangs des mots marqués fréquents par un dictionnaire (★ de Jitendex, ⭐ de JMdict).
    public let common: [Int32]

    public var count: Int { places.count }

    struct Entry {
        let order: KanaOrder, hash: UInt64, written: UInt64, id: Int64, common: Bool

        /// `nil` : lecture sans kana.
        init?(id: Int64, expression: String, reading: String, common: Bool) {
            guard let order = KanaOrder(reading) else { return nil }
            self.order = order; self.id = id; self.common = common
            hash = NotebookIndex.hash(expression: expression, reading: reading)
            written = NotebookIndex.hash(expression: expression, reading: "")
        }
    }

    init(_ entries: [Entry]) {
        // Les entrées d'un même mot (forme et lecture) se suivent, quel que soit leur dictionnaire.
        let sorted = entries.sorted { ($0.order, $0.hash, $0.id) < ($1.order, $1.hash, $1.id) }
        var words: [(place: Place, common: Bool, id: Int64)] = []
        var start = 0
        while start < sorted.count {
            var end = start + 1
            while end < sorted.count, sorted[end].hash == sorted[start].hash, sorted[end].order == sorted[start].order { end += 1 }
            words.append((Place(order: sorted[start].order, hash: sorted[start].hash, written: sorted[start].written, start: Int32(start), count: Int32(end - start)),
                          sorted[start..<end].contains { $0.common }, sorted[start].id))
            start = end
        }
        // Homophones : les fréquents d'abord, puis l'ordre du dictionnaire.
        words.sort { ($0.place.order, $0.common ? 0 : 1, $0.id) < ($1.place.order, $1.common ? 0 : 1, $1.id) }
        places = words.map(\.place)
        rows = sorted.map(\.id)
        common = words.indices.filter { words[$0].common }.map(Int32.init)
    }

    /// FNV-1a : stable d'un lancement à l'autre, contrairement à `Hasher`.
    private static func hash(expression: String, reading: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in reading.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        hash = (hash ^ 0x1F) &* 0x100_0000_01b3
        for byte in expression.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return hash
    }

    func rows(of word: Int) -> ArraySlice<Int64> {
        rows[Int(places[word].start)..<Int(places[word].start + places[word].count)]
    }

    public func letter(of word: Int) -> Character { places[word].order.first }
    /// Rang de son intercalaire dans `tabs`.
    public func tab(of word: Int) -> Int { places[word].order.tab }
    public static let tabs = ["あ", "か", "さ", "た", "な", "は", "ま", "や", "ら", "わ"]

    /// Rangs de ces mots, dans l'ordre du cahier ; un mot absent des dictionnaires actifs est ignoré.
    public func words(_ list: [(expression: String, reading: String)]) -> [Int32] {
        let wanted = Set(list.map { Self.hash(expression: $0.expression, reading: $0.reading.isEmpty ? $0.expression : $0.reading) })
        return places.indices.filter { wanted.contains(places[$0].hash) }.map(Int32.init)
    }

    /// Mots des livres, dans l'ordre du cahier : les lectures vues dans les livres (`reading`) ; pour une forme dont aucune n'est
    /// connue, une seule lecture, la fréquente d'abord.
    public func words(writtenAs list: [(expression: String, reading: String)]) -> [Int32] {
        let exact = Set(list.map { Self.hash(expression: $0.expression, reading: $0.reading) })
        let wanted = Set(list.map { Self.hash(expression: $0.expression, reading: "") }), common = Set(common)
        var best: [UInt64: (rank: Int, word: Int32)] = [:], found: [Int32] = []
        for index in places.indices where wanted.contains(places[index].written) {
            let isExact = exact.contains(places[index].hash)
            if isExact { found.append(Int32(index)) }
            let rank = isExact ? 0 : common.contains(Int32(index)) ? 1 : 2
            if rank < best[places[index].written]?.rank ?? .max { best[places[index].written] = (rank, Int32(index)) }
        }
        return (found + best.values.filter { $0.rank > 0 }.map(\.word)).sorted()
    }

    /// Place, dans `list` (tous les mots si `nil`), du premier mot rangé à `reading` ou après : là où s'ouvrirait un dictionnaire papier.
    public func position(of reading: String, in list: [Int32]?) -> Int {
        guard let order = KanaOrder(reading) else { return 0 }
        var low = 0, high = list?.count ?? count
        while low < high {
            let middle = (low + high) / 2
            if places[list.map { Int($0[middle]) } ?? middle].order < order { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

/// Ce qu'une ligne du cahier montre.
public struct NotebookWord: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case noun, suruNoun, verb, iAdjective, naAdjective, adverb, expression }

    /// Rang dans `NotebookIndex`.
    public let id: Int
    public let expression: String, reading: String
    public let kind: Kind?
    /// Sens du premier dictionnaire qui répond dans la langue voulue, sans mélanger deux dictionnaires.
    public let senses: [String]
    /// 塗って, 塗らない ; vide pour un nom.
    public let forms: [String]

    public var furigana: [JapaneseText.FuriganaSegment] { JapaneseText.distributeFurigana(expression, reading) }
}

extension DictionaryDatabase {
    /// Range tous les mots des dictionnaires donnés : une à trois secondes, hors du fil principal. Lecture seule ; annuler la
    /// tâche arrête la lecture (`CancellationError`).
    ///
    /// Laissés de côté : les noms propres (JMnedict : 670 000 noms de famille et de lieux noieraient le vocabulaire) les graphies
    /// anciennes, et les simples renvois de Jitendex (« → autre mot », numéro négatif). Le champ de recherche les trouve toujours.
    ///
    /// `starred` : mots marqués d'une étoile (forme et lecture), présents quoi qu'il en soit, même un nom propre.
    public func notebookIndex(dictionaryIds: Set<Int64>, starred: [(expression: String, reading: String)] = []) throws -> NotebookIndex {
        var entries: [NotebookIndex.Entry] = []
        try writer.read { db in
            let ids = try DictionaryInfo.filter(dictionaryIds.contains(Column("id"))).fetchAll(db)
                .filter { info in
                    DictionaryCatalog.entry(forInstalledTitle: info.title)?.role != .names
                        // Des mots français, sans aucune lecture en kana : 2,8 millions de lignes lues pour rien.
                        && !FrenchLookup.isFrenchMonolingual(title: info.title)
                }.compactMap(\.id)
            var kept: Set<Int64> = []
            for word in starred {
                let found = try Row.fetchAll(db, sql: """
                    SELECT id, expression, reading, instr(definitionTags, '★') > 0 OR instr(termTags, '⭐') > 0, dictionaryId FROM term
                    WHERE expression = ? AND reading = ? AND dictionaryId IN (\(dictionaryIds.map(String.init).joined(separator: ",")))
                    """, arguments: [word.expression, word.reading.isEmpty ? word.expression : word.reading])
                // Un mot courant étoilé n'amène pas les noms de famille qui s'écrivent pareil ; un nom propre étoilé, si.
                let usual = found.filter { ids.contains($0["dictionaryId"]) }
                for row in usual.isEmpty ? found : usual where kept.insert(row[0]).inserted {
                    if let entry = NotebookIndex.Entry(id: row[0], expression: row[1], reading: row[2], common: row[3]) { entries.append(entry) }
                }
            }
            guard !ids.isEmpty else { return }
            let cursor = try Row.fetchCursor(db, sql: """
                SELECT id, expression, reading, instr(definitionTags, '★') > 0 OR instr(termTags, '⭐') > 0 FROM term
                WHERE dictionaryId IN (\(Array(repeating: "?", count: ids.count).joined(separator: ","))) AND instr(definitionTags, 'old\u{A0}kanji') = 0
                    AND sequence >= 0
                """, arguments: StatementArguments(ids))
            while let row = try cursor.next() {
                if entries.count % 4096 == 0, Task.isCancelled { throw CancellationError() }
                if !kept.contains(row[0]), let entry = NotebookIndex.Entry(id: row[0], expression: row[1], reading: row[2], common: row[3]) { entries.append(entry) }
            }
        }
        return NotebookIndex(entries)
    }

    /// Contenu de ces mots, dans l'ordre demandé. `languages` : langues des sens, la préférée d'abord.
    public func notebookWords(_ words: [Int], in index: NotebookIndex, languages: [LexiconLanguage]) throws -> [NotebookWord] {
        try writer.read { db in
            let dictionaries = Dictionary(uniqueKeysWithValues: try DictionaryInfo.fetchAll(db).compactMap { info in info.id.map { ($0, info) } })
            return try words.compactMap { word in
                let ids = Array(index.rows(of: word))
                let rows = try Row.fetchAll(db, sql: """
                    SELECT dictionaryId, expression, reading, definitionTags, rules, score, glossary FROM term
                    WHERE id IN (\(Array(repeating: "?", count: ids.count).joined(separator: ","))) ORDER BY id
                    """, arguments: StatementArguments(ids))
                guard let first = rows.first else { return nil }
                let definitions = rows.map { row -> TermResult.Definition in
                    let tags = (row[3] as String).split(separator: " ").map { TagRow(name: String($0), category: "", order: 0, notes: "", score: 0) }
                    return TermResult.Definition(dictionaryId: row[0], dictionaryTitle: dictionaries[row[0]]?.title ?? "", tags: tags, termTags: [],
                                                 rules: (row[4] as String).split(separator: " ").map(String.init), glossaryJSON: row[6], score: row[5], sequence: 0)
                }.enumerated().sorted {
                    let a = dictionaries[$0.element.dictionaryId]?.priority ?? .max, b = dictionaries[$1.element.dictionaryId]?.priority ?? .max
                    return a != b ? a < b : $0.offset < $1.offset
                }.map(\.element)
                let term = TermResult(expression: first[1], reading: first[2], matchedText: first[1], inflectionRules: [], definitions: definitions,
                                      frequencies: [], pitches: [], ipa: [])
                return NotebookWord(id: word, term: term, languages: languages)
            }
        }
    }
}

extension NotebookWord {
    init(id: Int, term: TermResult, languages: [LexiconLanguage]) {
        self.id = id
        expression = term.expression
        reading = term.reading
        let codes = Set(term.definitions.flatMap { definition in
            definition.tags.map(\.name) + definition.rules + Self.codes.filter { definition.glossaryJSON.contains("\"code\":\"\($0)\"") }
        })
        let verb = codes.contains { $0.hasPrefix("v5") || $0.hasPrefix("v1") || ["vk", "vz", "vs-i", "vs-s"].contains($0) }
        if verb || (codes.contains("vs") && term.reading.hasSuffix("する")) { kind = .verb }
        else if codes.contains("vs") { kind = .suruNoun }
        else if codes.contains("adj-i") || codes.contains("adj-ix") { kind = .iAdjective }
        else if codes.contains("adj-na") { kind = .naAdjective }
        else if codes.contains("n") { kind = .noun }
        else if codes.contains("adv") { kind = .adverb }
        else if codes.contains("exp") { kind = .expression }
        else { kind = nil }

        var senses: [String] = []
        for language in languages + [.unknown] where senses.isEmpty {
            let mine = term.definitions.filter { LexiconLanguage.forDictionary(title: $0.dictionaryTitle) == language }
            for id in mine.map(\.dictionaryId) where senses.isEmpty {
                senses = mine.filter { $0.dictionaryId == id }.flatMap {
                    // Un dictionnaire japonais colle ses exemples et ses liens à la définition.
                    language == .unknown ? JapaneseExplanation.senses($0.glossaryJSON) : EnglishSenses.texts($0.glossaryJSON).map(\.question)
                }
                    .filter { !$0.isEmpty }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
            }
        }
        self.senses = senses
        let rows = Conjugation(term)?.rows ?? []
        forms = [rows.first { $0.kind == .te }?.yes?.plain.text, rows.first { $0.kind == .present }?.no?.plain.text].compactMap { $0 }
    }

    /// Classes que Jitendex n'écrit que dans la définition.
    private static let codes = ["n", "vs", "adj-ix", "adj-na", "adv", "exp"]
}

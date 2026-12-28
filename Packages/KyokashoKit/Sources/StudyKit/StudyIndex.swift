// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Mots et kanjis des leçons et des livres de mots, et les leçons où chacun revient : ce qui relie les trois. Construit sur les phrases du cours
/// seulement : une phrase gardée pour l'examen n'y laisse pas de trace.
public struct StudyIndex: Sendable {
    public struct Word: Identifiable, Hashable, Sendable {
        public var id: String { base }
        /// Forme de dictionnaire.
        public let base: String
        /// Lecture déduite de la forme écrite dans le livre. Un verbe irrégulier s'y trompe : le dictionnaire a le dernier mot.
        public fileprivate(set) var reading: String
        /// Sens donné par un livre de mots ; vide pour un mot croisé seulement dans des phrases.
        public fileprivate(set) var meaning = ""
        /// Vrai si ce sens est en français ; sinon, il est dans la langue du manuel.
        public fileprivate(set) var isFrench = false
        /// Clés `<livre>/<leçon>`, dans l'ordre des livres.
        public fileprivate(set) var lessons: [String]
    }
    public struct Kanji: Identifiable, Hashable, Sendable {
        public var id: Character { character }
        public let character: Character
        public fileprivate(set) var words: [String], lessons: [String]
    }

    /// Les plus croisés d'abord.
    public private(set) var words: [Word] = []
    public private(set) var kanji: [Kanji] = []
    private var byLesson: [String: [String]] = [:]
    private var places: [String: Int] = [:]
    private var kanjiPlaces: [Character: Int] = [:]

    public init() {}

    public init(_ books: [(book: StudyBook, choices: StudyChoices)]) {
        var words: [Word] = [], places: [String: Int] = [:]
        func place(_ base: String, _ reading: @autoclosure () -> String, _ lesson: String) -> Int {
            let place = places[base] ?? words.count
            if place == words.count {
                places[base] = place
                words.append(Word(base: base, reading: reading(), lessons: []))
            }
            if words[place].lessons.last != lesson { words[place].lessons.append(lesson) }
            if byLesson[lesson]?.contains(base) != true { byLesson[lesson, default: []].append(base) }
            return place
        }
        let listed = Set(books.flatMap { $0.book.entries.map(\.base) })
        for (book, choices) in books {
            for entry in book.entries {
                let place = place(entry.base, entry.reading, Self.key(book: book.id, lesson: entry.lesson))
                if entry.isSure { words[place].reading = entry.reading }
                if words[place].meaning.isEmpty { (words[place].meaning, words[place].isFrench) = (book.inFrench(entry.meaning), book.french[entry.meaning] != nil) }
            }
            for sentence in book.sentences where book.isUsable(sentence, choices) && !choices.reserved.contains(sentence.id) {
                let text = Array(sentence.ja), lesson = Self.key(book: book.id, lesson: sentence.lesson)
                for word in sentence.words where Self.isWorthLearning(word, listed) {
                    _ = place(word.base, Self.reading(of: word, in: text), lesson)
                }
            }
        }
        self.words = words.enumerated().sorted { ($1.element.lessons.count, $0.offset) < ($0.element.lessons.count, $1.offset) }.map(\.element)
        var found: [Character: Kanji] = [:], order: [Character: Int] = [:]
        for word in self.words {
            for character in Set(word.base) where ReadingCheck.isKanji(character) && character != "々" {
                order[character] = order[character] ?? order.count
                var kanji = found[character] ?? Kanji(character: character, words: [], lessons: [])
                kanji.words.append(word.base)
                for lesson in word.lessons where !kanji.lessons.contains(lesson) { kanji.lessons.append(lesson) }
                found[character] = kanji
            }
        }
        kanji = found.values.sorted { ($1.lessons.count, order[$0.character] ?? 0) < ($0.lessons.count, order[$1.character] ?? 0) }
        self.places = Dictionary(uniqueKeysWithValues: self.words.enumerated().map { ($1.base, $0) })
        kanjiPlaces = Dictionary(uniqueKeysWithValues: kanji.enumerated().map { ($1.character, $0) })
    }

    public static func key(book: String, lesson: String) -> String { "\(book)/\(lesson)" }

    public func word(_ base: String) -> Word? { places[base].map { words[$0] } }
    public func kanji(_ character: Character) -> Kanji? { kanjiPlaces[character].map { kanji[$0] } }
    /// Dans l'ordre des phrases de la leçon.
    public func words(ofLesson key: String) -> [Word] { (byLesson[key] ?? []).compactMap(word) }

    /// Un mot de sens, écrit avec un kanji ou en katakana, ou en hiragana s'il est dans un livre de mots (おいしい). Ni nombre, ni nom propre, ni mot dont
    /// la lecture n'est pas sûre, ni verbe d'appui en hiragana (« 食べて **いる** »).
    private static func isWorthLearning(_ word: StudyWord, _ listed: Set<String>) -> Bool {
        guard word.isSure, ["名詞", "動詞", "形容詞", "形状詞", "副詞"].contains(where: word.kind.hasPrefix), !word.kind.contains("数詞"), !word.kind.contains("固有名詞") else { return false }
        return word.base.contains(where: ReadingCheck.isKanji) || word.base.count > 1 && word.base.allSatisfy { ("ァ"..."ヶ").contains($0) || $0 == "ー" }
            || word.base.count > 1 && listed.contains(word.base) && !word.kind.contains("非自立")
    }

    /// « 払っ » lu « はらっ » donne « はらう » pour 払う : la fin en kana change, le début reste.
    static func reading(of word: StudyWord, in text: [Character]) -> String {
        let surface = Array(text[word.range]), base = Array(word.base)
        let stem = surface.reversed().drop { !ReadingCheck.isKanji($0) }.count
        let tail = surface.count - stem
        guard stem > 0, base.count >= stem, base.prefix(stem) == surface.prefix(stem), word.reading.count > tail else { return word.reading }
        return String(word.reading.dropLast(tail)) + String(base.dropFirst(stem))
    }
}

/// Vocabulaire anglais des constructions d'un manuel, montré en français. Un mot inconnu reste tel quel.
public enum FormTerms {
    private static let terms: [(String, String)] = [
        ("dictionary form|dicationary|dictionary|dict\\. form|standard form", "forme du dictionnaire"), ("casual form|casual|plain form|plain", "forme neutre"), ("polite form|polite", "forme polie"),
        ("non-past", "non passé"), ("past", "passé"), ("ま[すず] \\(stem form\\)", "(radical ます)"), ("ます stem|stem form|stem", "radical ます"), ("ない root|ない radical ます", "radical ない"),
        ("(て|た|ない|ば|ても|う|よう) (?:conditional form|conditional|form)", "forme en $1"), ("volitional form|volitional", "forme en う／よう"), ("potential form|potential", "forme potentielle"),
        ("time unit", "durée"), ("adjective|adj\\.?", "adjectif"), ("adverb", "adverbe"), ("particle", "particule"), ("phrase|clause", "proposition"), ("sentence", "phrase"),
        ("verb", "verbe"), ("noun", "nom"), ("number", "nombre"), ("exception", "exception"), ("same", "même"), ("spoken", "à l'oral"), ("or", "ou"), ("and", "et"),
    ]
    private static let rules = terms.compactMap { term in
        (try? NSRegularExpression(pattern: "(?<![A-Za-z])(?:\(term.0))(?![A-Za-z])", options: .caseInsensitive)).map { ($0, term.1) }
    }
    public static func french(_ text: String) -> String {
        rules.reduce(text) { $1.0.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: $1.1) }
    }
}

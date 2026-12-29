// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GrammarKit
import MorphologyKit

/// Retrouve la tournure d'une leçon dans ses phrases : écrite pareil, en kana au lieu des kanjis, ou conjuguée. Dans le doute, rien :
/// une phrase sans repère s'affiche sans surlignage et ne donne pas de question de grammaire.
public struct LessonPattern: Sendable {
    /// Façons d'écrire la tournure, la plus longue d'abord, telles quelles et en kana.
    private let written: [[Character]], sounds: [[Character]]
    /// Formes de base des mots de la tournure, sans la conjugaison finale : « わけにはいかない » → わけ に は 行く.
    private let lemmas: [[String]]
    /// Une tournure qui est un verbe (« 上げる ») se colle à un autre : « 書き上げた ». Son début, qui ne change pas en se conjuguant.
    private let verbs: [[Character]]

    public init(_ lesson: StudyLesson, tokens: ((String) -> [MeCab.Token])?) {
        let titles = Self.variants(lesson.title), sounds = Self.variants(lesson.reading)
        let cells = lesson.forms.joined().flatMap { cell in
            cell.components(separatedBy: CharacterSet(charactersIn: "+＋")).filter { $0.range(of: "[A-Za-z]", options: .regularExpression) == nil }.flatMap(Self.variants)
        }.filter { cell in
            // « い » de « い-adjective + い » n'est pas la tournure : une case doit ressembler au titre.
            cell.count >= 2 && (titles + sounds).contains { title in zip(cell, cell.dropFirst()).contains { title.contains(String([$0, $1])) } }
        }
        let all = Self.unique(titles + cells)
        written = all.map(Array.init)
        self.sounds = Self.unique((sounds + all).map(ReadingCheck.hiragana).filter { $0.count >= 2 && !$0.contains(where: ReadingCheck.isKanji) }).map(Array.init)
        let split = tokens.map { tokens in titles.map { (title: $0, words: tokens($0)) } } ?? []
        lemmas = split.flatMap { title, words -> [[String]] in
            var words = words
            while words.count > 1, let last = words.last, last.pos.first == "助動詞" { words.removeLast() }
            // « に応じて » s'écrit aussi « に応じ、 ».
            let short = words.count > 2 && words.last?.surface == "て" ? [Array(words.dropLast())] : []
            return ([words] + short).filter { $0.count >= 2 || $0.map(\.surface).joined().count >= (title.contains(where: ReadingCheck.isKanji) ? 2 : 3) }.map { $0.map(Self.lemma) }
        }
        verbs = split.compactMap { title, words in
            words.count == 1 && words[0].pos.first == "動詞" && title.count >= 2 ? Array(title.dropLast()) : nil
        }
    }

    /// Zone de la tournure, en caractères.
    public func mark(in sentence: String, rubies: [ReadingCheck.Ruby], tokens: [MeCab.Token]) -> Range<Int>? {
        let characters = Array(sentence)
        let words = tokens.compactMap { token in Self.characters(token.range, in: sentence).map { (token: token, range: $0) } }
        let starts = Set(words.map(\.range.lowerBound))
        func isStart(_ index: Int) -> Bool { starts.isEmpty || starts.contains(index) }

        for form in written {
            var found = Self.places(of: form, in: characters)
            // Au milieu d'un mot (« 血まみれ »), seulement si la tournure est assez longue pour ne pas y être par hasard.
            if form.count < 3 || found.count > 1 { found = found.filter { isStart($0.lowerBound) } }
            // Une particule seule est partout : elle ne compte que si elle n'y est qu'une fois.
            if form.count <= 2, found.count > 1 { continue }
            if let first = found.first { return first }
        }
        // Le même texte en kana, avec la place de chaque kana dans la phrase.
        var kana: [Character] = [], places: [Range<Int>] = [], index = 0
        while index < characters.count {
            if let ruby = rubies.first(where: { $0.start == index }) {
                for character in ruby.reading { kana.append(character); places.append(ruby.range) }
                index = ruby.end
            } else {
                kana += Array(ReadingCheck.hiragana(String(characters[index])))
                places.append(index..<(index + 1))
                index += 1
            }
        }
        for form in sounds where form.count >= 3 {
            let found = Self.places(of: form, in: kana).map { places[$0.lowerBound].lowerBound..<places[$0.upperBound - 1].upperBound }.filter { isStart($0.lowerBound) }
            if let first = found.first { return first }
        }
        let bases = words.map { Self.lemma($0.token) }
        for form in lemmas where form.count <= bases.count {
            guard let start = (0...(bases.count - form.count)).first(where: { Array(bases[$0..<($0 + form.count)]) == form }) else { continue }
            // La conjugaison et la politesse qui suivent font partie de la tournure : « わけにはいきません ».
            var end = start + form.count
            while end < words.count, Self.isEnding(words[end].token) { end += 1 }
            return words[start].range.lowerBound..<words[end - 1].range.upperBound
        }
        for stem in verbs {
            for index in words.indices where words[index].token.pos.first == "動詞" {
                let range = words[index].range
                guard let start = Self.places(of: stem, in: Array(characters[range])).last?.lowerBound, start > 0 || (index > 0 && words[index - 1].token.pos.first == "動詞") else { continue }
                var end = index + 1
                while end < words.count, Self.isEnding(words[end].token) { end += 1 }
                return (range.lowerBound + start)..<words[end - 1].range.upperBound
            }
        }
        return nil
    }

    static func isEnding(_ token: MeCab.Token) -> Bool { token.pos.first == "助動詞" || (token.pos.first == "助詞" && ["て", "で", "ば"].contains(token.surface)) }
    /// です et だ sont la même tournure, plus ou moins polie.
    private static func lemma(_ token: MeCab.Token) -> String { token.lemma == "です" ? "だ" : token.lemma }

    /// Chaque écriture d'un titre, avec puis sans ce qui est entre parenthèses.
    static func pieces(_ title: String) -> [String] {
        title.components(separatedBy: CharacterSet(charactersIn: "/／・、,;；")).flatMap { part -> [String] in
            let part = part.filter { !$0.isWhitespace }.replacingOccurrences(of: "(", with: "（").replacingOccurrences(of: ")", with: "）")
            return [part.replacingOccurrences(of: "[（）]", with: "", options: .regularExpression), part.replacingOccurrences(of: "（[^）]*）", with: "", options: .regularExpression)]
        }
    }

    /// Un titre peut réunir plusieurs écritures : « ようが / ようと », « 以上（は） », « 何も〜ない ».
    static func variants(_ title: String) -> [String] {
        // Des deux côtés d'un 〜, le morceau le plus long porte la tournure.
        let longest = pieces(title).compactMap { part in part.components(separatedBy: CharacterSet(charactersIn: "〜～~…")).max { $0.count < $1.count } }
        return unique(longest.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter(LessonPages.hasJapanese))
    }

    private static func unique(_ forms: [String]) -> [String] {
        var seen: Set<String> = []
        return forms.filter { !$0.isEmpty && seen.insert($0).inserted }.sorted { $0.count > $1.count }
    }

    private static func places(of form: [Character], in text: [Character]) -> [Range<Int>] {
        guard !form.isEmpty, form.count <= text.count else { return [] }
        return (0...(text.count - form.count)).filter { text[$0..<($0 + form.count)].elementsEqual(form) }.map { $0..<($0 + form.count) }
    }

    static func characters(_ range: NSRange, in text: String) -> Range<Int>? {
        guard let range = Range(range, in: text) else { return nil }
        let start = text.distance(from: text.startIndex, to: range.lowerBound)
        return start..<(start + text.distance(from: range.lowerBound, to: range.upperBound))
    }
}

/// Relie une leçon d'un manuel aux fiches de l'app sur la même tournure. Plusieurs fiches : plusieurs sens, montrés tous.
public struct LessonLink: Sendable {
    private let cards: [String: [GrammarPoint]]

    public init(_ points: [GrammarPoint]) {
        cards = points.reduce(into: [:]) { cards, point in
            for form in Set(Self.forms(point.title)) { cards[form, default: []].append(point) }
        }
    }

    /// Un titre d'une ou deux lettres (« に », « さ ») existe à tous les niveaux : il ne relie que des fiches du même niveau, ou du voisin.
    public func cards(for lesson: StudyLesson, level: String) -> [GrammarPoint] {
        let forms = Self.forms(lesson.title) + (lesson.reading.isEmpty ? [] : Self.forms(lesson.reading))
        var seen: Set<String> = []
        func distance(_ point: GrammarPoint) -> Int { abs(Self.rank(point.level) - Self.rank(level)) }
        return forms.flatMap { form in (cards[form] ?? []).filter { form.count > 2 || distance($0) <= 1 } }
            .filter { seen.insert($0.id).inserted }.sorted { distance($0) < distance($1) }
    }

    private static func rank(_ level: String) -> Int { GrammarBook.levels.firstIndex(of: level) ?? 2 }

    /// La tournure entière, trous compris : « あまり〜ない » n'est pas « 〜あまり », ni « も » « 〜も〜ば〜も ».
    private static func forms(_ title: String) -> [String] {
        let title = title.replacingOccurrences(of: "[～~…]+", with: "〜", options: .regularExpression)
        return Set(LessonPattern.pieces(title).map { ReadingCheck.hiragana($0.trimmingCharacters(in: CharacterSet(charactersIn: "〜").union(.punctuationCharacters))) }.filter(LessonPages.hasJapanese)).sorted()
    }
}

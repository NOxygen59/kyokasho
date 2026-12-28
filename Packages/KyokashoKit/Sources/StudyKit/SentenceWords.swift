// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Lectures imprimées dans un livre, comptées : une faute de l'IA (« ざっねん ») ne revient pas, une vraie lecture (« わたし »), si.
public struct HeardReadings: Sendable {
    private var counts: [String: Int] = [:]
    public init() {}
    mutating func hear(_ surface: String, _ reading: String) { counts["\(surface)\t\(reading)", default: 0] += 1 }
    func isUsual(_ surface: String, _ reading: String) -> Bool { counts["\(surface)\t\(reading)", default: 0] >= 2 }
}

/// Compare la lecture du livre et celle de l'analyseur, groupe de mots par groupe de mots.
struct SentenceWords {
    /// Des mots qui se partagent une même suite de kanjis (« 日本語教師 » : 日本, 語, 教師), ou un mot seul.
    private struct Group { let words: ArraySlice<(token: MeCab.Token, range: Range<Int>)>, range: Range<Int>, book: String, analyzed: String }
    private let groups: [Group]
    private let characters: [Character]
    private let placed: [(token: MeCab.Token, range: Range<Int>)]
    private(set) var rubies: [ReadingCheck.Ruby]
    private(set) var words: [StudyWord] = []
    /// Une lecture au moins ne ressemble en rien à celle de l'analyseur : mot rare, ou kanji lu de travers par l'IA.
    private(set) var isUnusual = false

    init(_ sentence: String, _ tokens: [MeCab.Token], rubies: [ReadingCheck.Ruby]) {
        characters = Array(sentence)
        self.rubies = rubies
        placed = tokens.compactMap { token in LessonPattern.characters(token.range, in: sentence).map { (token: token, range: $0) } }
        var groups: [Group] = [], index = 0
        while index < placed.count {
            var end = index + 1, range = placed[index].range
            while end < placed.count, rubies.contains(where: { $0.range.overlaps(range) && $0.end > range.upperBound }) {
                range = range.lowerBound..<placed[end].range.upperBound
                end += 1
            }
            if let book = Self.reading(of: range, characters, rubies) {
                groups.append(Group(words: placed[index..<end], range: range, book: book, analyzed: placed[index..<end].map { Self.reading($0.token) }.joined()))
            }
            index = end
        }
        self.groups = groups
    }

    func tell(_ heard: inout HeardReadings) { for group in groups { heard.hear(String(characters[group.range]), group.book) } }

    /// Tranche entre les deux lectures. Le livre l'emporte s'il se répète ; une lettre d'écart isolée est une faute de l'IA.
    mutating func settle(_ heard: HeardReadings) {
        for group in groups {
            let agreed = group.book == group.analyzed, usual = heard.isUsual(String(characters[group.range]), group.book)
            if !agreed, !usual {
                guard !group.analyzed.isEmpty, Self.isOneLetterApart(group.book, group.analyzed) else {
                    // Pas de furigana plutôt qu'un furigana peut-être faux.
                    rubies.removeAll { $0.range.overlaps(group.range) }
                    isUnusual = true
                    continue
                }
                correct(group)
            }
            // À plusieurs, seul l'accord dit quelle part de la lecture va à quel mot.
            guard agreed || group.words.count == 1 || !usual else { continue }
            for word in group.words {
                guard let candidate = PageWordCandidates.words([word.token]).first else { continue }
                let token = word.token
                let base = token.form.isEmpty ? token.surface : token.written.isEmpty ? candidate.expression : token.written
                words.append(StudyWord(start: word.range.lowerBound, end: word.range.upperBound, tail: token.form.isEmpty ? word.range.upperBound : tail(after: word.range),
                                       base: base, lemma: token.lemma.isEmpty || token.lemma == base ? nil : token.lemma,
                                       reading: usual && group.words.count == 1 ? group.book : Self.reading(token), isSure: agreed || usual,
                                       kind: token.pos.prefix(3).filter { $0 != "*" }.joined(separator: "-"), form: token.form))
            }
        }
    }

    private func tail(after range: Range<Int>) -> Int {
        var end = range.upperBound
        for word in placed where word.range.lowerBound == end && LessonPattern.isEnding(word.token) { end = word.range.upperBound }
        return end
    }

    /// Début de chaque groupe de mots : un nom, un verbe ou un adverbe, avec ce qui s'y accroche.
    var cuts: [Int] {
        let attached: Set<String> = ["助詞", "助動詞", "接尾辞", "補助記号", "記号", "空白"]
        return placed.indices.filter { index in
            let pos = placed[index].token.pos
            guard let kind = pos.first, !attached.contains(kind) else { return false }
            guard index > 0 else { return true }
            let before = placed[index - 1].token
            // « 食べて | いる » et « 話 | する » ne se coupent pas ; « お | 金 » non plus, ni deux noms collés.
            if pos.contains("非自立可能"), before.surface.hasSuffix("て") || before.surface.hasSuffix("で") || before.pos.contains("サ変可能") { return false }
            // « 食べ | すぎる », « 遅 | すぎる » et « 美味し | そうな » : un radical garde ce qui le finit.
            if pos.contains("非自立可能") || pos.contains("助動詞語幹"), before.form.hasPrefix("語幹") || before.pos.first == "動詞" && before.form.hasPrefix("連用形") { return false }
            return before.pos.first != "接頭辞" && !(kind == "名詞" && before.pos.first == "名詞")
        }.map { placed[$0].range.lowerBound }
    }

    /// Le furigana fautif prend la lecture de l'analyseur, sans les kana déjà écrits de part et d'autre du kanji.
    private mutating func correct(_ group: Group) {
        let inside = rubies.indices.filter { rubies[$0].range.overlaps(group.range) }
        guard inside.count == 1, let index = inside.first else { return }
        let before = rubies[index].start - group.range.lowerBound, after = group.range.upperBound - rubies[index].end
        guard group.analyzed.count > before + after else { return }
        rubies[index] = ReadingCheck.Ruby(start: rubies[index].start, end: rubies[index].end, reading: String(group.analyzed.dropFirst(before).dropLast(after)))
    }

    /// Un mot sans kanji se lit comme il s'écrit ; l'analyseur, lui, écrit « ショオト » pour ショート.
    private static func reading(_ token: MeCab.Token) -> String { ReadingCheck.hiragana(token.surface.contains(where: ReadingCheck.isKanji) ? token.reading : token.surface) }

    /// Lecture d'un morceau de phrase d'après la ligne du livre ; `nil` : un kanji sans lecture, ou une suite coupée.
    static func reading(of range: Range<Int>, _ characters: [Character], _ rubies: [ReadingCheck.Ruby]) -> String? {
        var out = "", index = range.lowerBound
        while index < range.upperBound {
            if let ruby = rubies.first(where: { $0.range.contains(index) }) {
                guard ruby.start == index, ruby.end <= range.upperBound else { return nil }
                out += ruby.reading
                index = ruby.end
            } else {
                guard !ReadingCheck.isKanji(characters[index]) else { return nil }
                out += ReadingCheck.hiragana(String(characters[index]))
                index += 1
            }
        }
        return out
    }

    /// Une lettre en plus, en moins ou changée.
    static func isOneLetterApart(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.count <= b.count ? (Array(a), Array(b)) : (Array(b), Array(a))
        guard long.count - short.count <= 1, let first = zip(short, long).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset else { return long.count - short.count <= 1 }
        return long.count == short.count ? short[(first + 1)...] == long[(first + 1)...] : short[first...] == long[(first + 1)...]
    }
}

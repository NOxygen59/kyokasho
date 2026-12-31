// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// La question posée par une carte : plus le souvenir tient, plus elle demande d'effort. Déduite de ce que FSRS sait déjà,
/// rien de nouveau dans la base ; une carte oubliée revient à la première.
public enum CardStep: Int, CaseIterable, Sendable {
    case recognize, read, write

    /// Solidité du souvenir, en jours, à partir de laquelle l'étape est posée.
    private var stability: Double {
        switch self {
        case .recognize: return 0
        case .read: return 7
        case .write: return 30
        }
    }

    public static func steps(of card: StudyCard, writes: Bool) -> [CardStep] {
        // Certains dictionnaires répètent le mot à la place de sa lecture.
        let word = card.fields["Mot"] ?? "", reading = card.fields["Lecture"] ?? ""
        guard !GrammarCard.isGrammar(card), hasKanji(word), reading.contains(where: isKana), !hasKanji(reading) else { return [.recognize] }
        // Une case par signe : au-delà de six, elles seraient trop petites pour y écrire.
        return writes && word.count <= 6 ? allCases : [.recognize, .read]
    }

    public static func of(_ card: StudyCard, writes: Bool) -> CardStep {
        guard card.state == .review else { return .recognize }
        return steps(of: card, writes: writes).last { card.stability >= $0.stability } ?? .recognize
    }
}

private func hasKanji(_ text: some StringProtocol) -> Bool { text.unicodeScalars.contains { $0.properties.isIdeographic || $0 == "々" } }
private func isKana(_ character: Character) -> Bool { character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FA).contains($0.value) } }

/// Une phrase enregistrée dans une carte (HTML), pour l'écran : son texte, le mot en gras et ses lectures. Index en caractères.
public struct CardSentence: Equatable, Sendable {
    public struct Ruby: Equatable, Sendable {
        public let range: Range<Int>, reading: String
        public init(range: Range<Int>, reading: String) { (self.range, self.reading) = (range, reading) }
    }
    public struct Piece: Equatable, Sendable {
        public let text: String, reading: String, isMarked: Bool
    }

    public private(set) var text = ""
    public private(set) var mark: Range<Int>?
    /// Faux quand le gras désigne un autre mot : celui d'avant une correction de la carte.
    private var marksWord = false
    public private(set) var rubies: [Ruby] = []

    /// `furigana` : phrase au format Anki (`食[た]べる`), celui des cartes de grammaire. Ailleurs, un crochet reste du texte.
    /// `locate` : où est le mot de la carte, tel quel ou conjugué, dans la phrase ou dans son gras.
    public init(_ html: String, furigana: Bool = false, locate: (String) -> Range<String.Index>? = { _ in nil }) {
        var out: [Character] = [], from: Int?, to: Int?, isReading = false, rest = Substring(html)
        while let next = rest.first {
            if next == "<", let end = rest.firstIndex(of: ">") {
                switch rest[rest.index(after: rest.startIndex)..<end].lowercased() {
                case "b": if from == nil { from = out.count }
                case "/b": if to == nil { to = out.count }
                case let tag where tag.hasPrefix("br"): out.append(" ")
                // Une lecture collée depuis une page web donnerait la réponse.
                case let tag where tag.hasPrefix("rt") || tag.hasPrefix("rp"): isReading = true
                case "/rt", "/rp", "/ruby": isReading = false
                default: break
                }
                rest = rest[rest.index(after: end)...]
            } else if isReading {
                rest = rest.dropFirst()
            } else if furigana, next == "[", let end = rest.firstIndex(of: "]") {
                // La lecture porte sur ce qui suit la dernière espace, ou la lecture d'avant.
                var start = rubies.last?.range.upperBound ?? 0
                if let space = out.lastIndex(of: " "), space >= start {
                    out.remove(at: space)
                    if let at = from, at > space { from = at - 1 }
                    if let at = to, at > space { to = at - 1 }
                    start = space
                }
                if start < out.count { rubies.append(Ruby(range: start..<out.count, reading: String(rest[rest.index(after: rest.startIndex)..<end]))) }
                rest = rest[rest.index(after: end)...]
            } else if next == "&", let entity = Self.entities.first(where: { rest.hasPrefix($0.key) }) {
                out.append(entity.value)
                rest = rest.dropFirst(entity.key.count)
            } else {
                out.append(next)
                rest = rest.dropFirst()
            }
        }
        text = String(out)
        if let from, let to, from < to {
            mark = from..<to
            marksWord = locate(String(out[from..<to])) != nil
            return
        }
        mark = locate(text).map { place in
            let start = text.distance(from: text.startIndex, to: place.lowerBound)
            return start..<start + text[place].count
        }
        marksWord = mark != nil
    }

    /// La phrase peut servir à demander la lecture : le mot y est, en kanjis, entier, et rien ne donne la réponse. Au doute, la carte montre le mot seul.
    public func asksReading(_ reading: String) -> Bool {
        let chars = Array(text)
        func isKanji(_ character: Character) -> Bool { hasKanji(String(character)) }
        guard let mark, marksWord, chars[mark].contains(where: isKanji) else { return false }
        // 出来る, 目立つ, 3人, 人々 : le mot fait peut-être partie d'un autre, qui se lit autrement.
        if isKanji(chars[mark.lowerBound]), let before = chars[..<mark.lowerBound].last, isKanji(before) || before.isNumber { return false }
        if isKanji(chars[mark.upperBound - 1]), let after = chars[mark.upperBound...].first, isKanji(after) { return false }
        func kana(_ text: String) -> String { text.applyingTransform(.hiraganaToKatakana, reverse: false) ?? text }
        func has(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        let given = NSRegularExpression.escapedPattern(for: kana(reading))
        // Une lecture courte (き) est partout dans une phrase : elle ne compte que seule entre deux signes, ou en katakana.
        if has(reading.count > 2 ? given : "(?<!\\p{L})\(given)(?!\\p{L})", kana(text)) || has("(?<![\\p{Katakana}ー])\(given)(?![\\p{Katakana}ー])", text) { return false }
        // « 猫（ねこ） », « 猫はねこと読みます ».
        return !has("と読|とよ[みむ]|\\p{Han}\\p{Hiragana}*\\s*[(（\\[［〔《〈【{｛][^)）\\]］〕》〉】}｝]*[\\p{Hiragana}\\p{Katakana}]", text)
    }

    /// Les lectures sans celle du mot, là où il est et partout où il revient.
    public func withoutAnswer(_ rubies: [Ruby]) -> [Ruby] {
        guard let mark else { return rubies }
        let chars = Array(text), word = String(chars[mark])
        return rubies.filter { ruby in
            let base = String(chars[ruby.range])
            return !ruby.range.overlaps(mark) && !base.contains(word) && !word.contains(base)
        }
    }

    /// La phrase en morceaux que rien ne coupe, pour passer à la ligne entre eux : un mot et sa lecture, ou un signe et ce qui ne commence pas une ligne.
    public func units(_ rubies: [Ruby]) -> [[Piece]] {
        let chars = Array(text), readings = Dictionary(rubies.filter { !$0.range.isEmpty && $0.range.upperBound <= chars.count }.map { ($0.range.lowerBound, $0) }) { first, _ in first }
        var units: [[Piece]] = [], i = 0
        while i < chars.count {
            let end = readings[i]?.range.upperBound ?? i + 1
            let piece = Piece(text: String(chars[i..<end]), reading: readings[i]?.reading ?? "", isMarked: mark?.overlaps(i..<end) ?? false)
            if i > 0, Self.neverFirst.contains(chars[i]) || Self.neverLast.contains(chars[i - 1]) { units[units.count - 1].append(piece) } else { units.append([piece]) }
            i = end
        }
        return units
    }

    private static let neverFirst: Set<Character> = Set("、。，．,.・：；:;？！?!」』）)］】〉》…ーゃゅょっぁぃぅぇぉャュョッァィゥェォ々 　")
    private static let neverLast: Set<Character> = Set("「『（(［【〈《")
    private static let entities: [String: Character] = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&nbsp;": " "]
}

/// Le sens à montrer au dos d'une carte : un seul, court.
public enum CardMeaning {
    /// Le sens de la carte, s'il est seul et court : écrit à la main ou pris dans le lexique.
    public static func alone(_ html: String) -> String? {
        let senses = CardTemplate.lines(html)
        return senses.count == 1 && senses[0].count <= 60 ? senses[0] : nil
    }

    /// Le français gardé pour une des définitions de la carte, dans leur ordre ; `nil` s'il a été gardé pour une autre.
    public static func kept(_ kept: [(source: String, french: String)], for html: String) -> String? {
        CardTemplate.lines(html).lazy.compactMap { line in
            if let whole = kept.first(where: { $0.french == line || $0.source == line }) { return whole.french }
            let shared = Set(kept.filter { $0.source.components(separatedBy: "; ").contains(line) }.map(\.french))
            return shared.count == 1 ? shared.first : nil
        }.first
    }

    /// Le premier sens de la carte, coupé s'il est long : le reste est sous « Plus ».
    public static func first(_ html: String) -> String? {
        CardTemplate.lines(html).first.map { $0.count > 80 ? $0.prefix(80) + "…" : $0 }
    }
}

public extension NoteTemplate {
    /// Modèle fourni, jamais retouché : ses cartes prennent l'écran de l'app. Sinon, c'est son affichage à lui qui compte.
    var isOriginal: Bool {
        [NoteTemplate.japaneseWord, .japaneseGrammar].contains { $0.front == front && $0.back == back && $0.css == css }
    }
}

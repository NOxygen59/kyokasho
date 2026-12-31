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
        guard !GrammarCard.isGrammar(card), hasKanji(word), !reading.isEmpty, !hasKanji(reading) else { return [.recognize] }
        // Une case par signe : au-delà de six, elles seraient trop petites pour y écrire.
        return writes && word.count <= 6 ? allCases : [.recognize, .read]
    }

    public static func of(_ card: StudyCard, writes: Bool) -> CardStep {
        guard card.state == .review else { return .recognize }
        return steps(of: card, writes: writes).last { card.stability >= $0.stability } ?? .recognize
    }
}

private func hasKanji(_ text: some StringProtocol) -> Bool { text.unicodeScalars.contains { $0.properties.isIdeographic } }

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
    public private(set) var rubies: [Ruby] = []

    /// `furigana` : phrase au format Anki (`食[た]べる`), celui des cartes de grammaire. Ailleurs, un crochet reste du texte.
    /// `word` : le mot de la carte, retrouvé par ses kanjis quand la phrase le conjugue et que rien n'y est en gras.
    public init(_ html: String, furigana: Bool = false, word: String = "") {
        var out: [Character] = [], from: Int?, to: Int?, rest = Substring(html)
        while let next = rest.first {
            if next == "<", let end = rest.firstIndex(of: ">") {
                switch rest[rest.index(after: rest.startIndex)..<end].lowercased() {
                case "b": if from == nil { from = out.count }
                case "/b": if to == nil { to = out.count }
                case let tag where tag.hasPrefix("br"): out.append(" ")
                default: break
                }
                rest = rest[rest.index(after: end)...]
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
        if let from, let to, from < to { mark = from..<to; return }
        let word = Array(word)
        guard let last = word.lastIndex(where: { hasKanji(String($0)) }),
              let start = out.indices.first(where: { out[$0...].starts(with: word[...last]) }) else { return }
        mark = start..<start + zip(out[start...], word).prefix { $0 == $1 }.count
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

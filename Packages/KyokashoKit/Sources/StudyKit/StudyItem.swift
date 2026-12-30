// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GrammarKit

/// Une ligne d'« Étudier » : la leçon d'un manuel avec les fiches de l'app qui l'expliquent, ou une fiche seule.
public struct StudyItem: Identifiable, Sendable {
    /// `<livre>/<leçon>`, ou `fiche/<fiche>` : la clé du suivi.
    public let id: String
    public let title: String
    /// En français dès qu'une fiche l'explique ou que le manuel est traduit, sinon dans la langue du manuel.
    public let meaning: String
    public let level: String
    public let book: String?
    public let lesson: StudyLesson?
    public let points: [GrammarPoint]
    /// La fiche qui explique la leçon : celle choisie à la relecture, sinon la seule liée. Entre plusieurs sens, l'app ne devine pas.
    public let explained: GrammarPoint?

    public init(_ lesson: StudyLesson, of book: StudyBook, points: [GrammarPoint]) {
        (id, title, level) = (StudyIndex.key(book: book.id, lesson: lesson.id), lesson.title, book.level)
        (self.book, self.lesson, self.points) = (book.id, lesson, points)
        explained = lesson.card.map { card in points.first { $0.id == card } } ?? (points.count == 1 ? points.first : nil)
        meaning = book.french[lesson.meaning] ?? explained?.meaning ?? lesson.meaning
    }
    public init(_ point: GrammarPoint) {
        (id, title, level, meaning) = (Self.id(point), point.title, point.level, point.meaning)
        (book, lesson, points, explained) = (nil, nil, [point], point)
    }
    public static func id(_ point: GrammarPoint) -> String { "fiche/\(point.id)" }

    /// Lecture qui range en あいうえお.
    var kana: String {
        guard let lesson else { return points.first.map { StudyFilter.reading($0.id) } ?? title }
        return ReadingCheck.hiragana(lesson.reading.isEmpty ? title : lesson.reading).filter { $0.unicodeScalars.allSatisfy(ReadingCheck.isKana) }
    }
}

/// Choix de la liste des leçons : état, présence dans les livres et ordre. Ne lit rien, ne garde rien : l'écran donne l'état de chacune.
public struct StudyFilter: Equatable, Sendable {
    public enum Status: String, CaseIterable, Sendable { case all, toLearn, inReview, known }
    public enum Order: String, CaseIterable, Sendable { case book, frequent, kana }
    public var status: Status
    public var order: Order
    /// Seulement les tournures lues quelque part dans les livres de la bibliothèque.
    public var isInBooks: Bool

    public init(status: Status = .all, order: Order = .book, isInBooks: Bool = false) { (self.status, self.order, self.isInBooks) = (status, order, isInBooks) }

    /// Un ordre ne cache rien : il ne compte pas comme un filtre.
    public var isActive: Bool { status != .all || isInBooks }

    /// À égalité, l'ordre reçu est gardé (celui du livre). `pages` : pages où chaque fiche a été lue.
    public func apply(to items: [StudyItem], pages: [String: Int], isKnown: (StudyItem) -> Bool, inReview: (StudyItem) -> Bool) -> [StudyItem] {
        func count(_ item: StudyItem) -> Int { item.explained.map { pages[$0.id, default: 0] } ?? 0 }
        let kept = items.filter { item in
            guard !isInBooks || count(item) > 0 else { return false }
            switch status {
            case .all: return true
            case .toLearn: return !isKnown(item) && !inReview(item)
            case .inReview: return inReview(item)
            case .known: return isKnown(item)
            }
        }
        switch order {
        case .book: return kept
        case .frequent: return kept.enumerated().sorted { (count($1.element), $0.offset) < (count($0.element), $1.offset) }.map(\.element)
        case .kana:
            let locale = Locale(identifier: "ja_JP")
            return kept.map { (item: $0, kana: $0.kana) }.enumerated().sorted {
                let order = $0.element.kana.compare($1.element.kana, locale: locale)
                return order == .orderedSame ? $0.offset < $1.offset : order == .orderedAscending
            }.map(\.element.item)
        }
    }

    /// L'identifiant d'une fiche est sa lecture en lettres latines (`te-kudasai`) : il donne l'ordre あいうえお sans champ de plus.
    /// Un mot français ou un numéro en fin d'identifiant distingue deux emplois (`ga-mais`, `nj-tara-2`) : il ne se lit pas.
    static func reading(_ id: String) -> String {
        let notes: Set<Substring> = ["nj", "cours", "etat", "mais", "but", "interdit", "indirect", "cause", "critique", "regle"]
        // « nn » est ん devant な, に, ぬ, ね ou の ; sans l'apostrophe, il serait lu っ.
        let latin = id.split(separator: "-").filter { !notes.contains($0) && Int($0) == nil }.joined().replacingOccurrences(of: "nn", with: "n'n")
        return latin.applyingTransform(.latinToHiragana, reverse: false) ?? id
    }
}

/// Recherche d'Étudier dans un titre, une lecture ou un sens.
public enum StudySearch {
    /// 0 : le mot entier ; 1 : le début d'un mot ; `nil` : rien. « pendant » ne trouve ni « cependant » ni « indépendant ». Le japonais n'a pas
    /// d'espaces : il suffit que le texte y soit.
    public static func rank(_ text: String, in fields: [String]) -> Int? {
        guard let first = text.first else { return nil }
        let isLatin = Self.isLatin(first)
        var best: Int?
        for field in fields {
            var from = field.startIndex
            while let found = field.range(of: text, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: from..<field.endIndex) {
                let isStart = found.lowerBound == field.startIndex || isLatin && !Self.isLatin(field[field.index(before: found.lowerBound)])
                let isEnd = found.upperBound == field.endIndex || isLatin && !Self.isLatin(field[found.upperBound])
                if isStart && isEnd { return 0 }
                if isStart || !isLatin { best = 1 }
                from = found.upperBound
            }
        }
        return best
    }

    /// Un mot entier d'abord, puis du niveau le plus facile au plus difficile, puis le plus court. `levels` : ce qui porte chaque nom, un niveau
    /// après l'autre ; un nom vu à plusieurs niveaux garde sa meilleure place. Vide si la tâche est abandonnée.
    public static func best(_ text: String, _ levels: [[(name: String, fields: [String])]]) -> [String] {
        var places: [String: (rank: Int, level: Int)] = [:]
        for (level, items) in levels.enumerated() {
            for item in items where places[item.name]?.rank != 0 {
                if Task.isCancelled { return [] }
                guard let rank = rank(text, in: item.fields), rank < places[item.name]?.rank ?? .max else { continue }
                places[item.name] = (rank, level)
            }
        }
        return places.sorted { ($0.value.rank, $0.value.level, $0.key.count, $0.key) < ($1.value.rank, $1.value.level, $1.key.count, $1.key) }.map(\.key)
    }

    private static func isLatin(_ character: Character) -> Bool { character.isLetter && (character.unicodeScalars.first?.value ?? .max) < 0x250 }
}

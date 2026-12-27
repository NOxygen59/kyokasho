// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Choix de la liste des fiches : niveaux, état et ordre. Ne lit rien, ne garde rien : l'écran donne l'état de chaque fiche.
public struct GrammarFilter: Hashable, Sendable {
    public enum Status: String, CaseIterable, Sendable { case all, toLearn, inReview, known }
    public enum Order: String, CaseIterable, Sendable { case frequent, level, kana }

    /// Vide : tous les niveaux.
    public var levels: Set<String>
    public var status: Status
    public var order: Order

    public init(levels: Set<String> = [], status: Status = .all, order: Order = .level) {
        self.levels = levels
        self.status = status
        self.order = order
    }

    /// Un ordre ne cache rien : il ne compte pas comme un filtre.
    public var isActive: Bool { !levels.isEmpty || status != .all }

    /// À égalité, l'ordre du recueil est gardé (N5 d'abord).
    public func apply(to points: [GrammarPoint], pages: [String: Int], known: Set<String>, inReview: (String) -> Bool) -> [GrammarPoint] {
        let kept = points.filter { point in
            guard levels.isEmpty || levels.contains(point.level) else { return false }
            switch status {
            case .all: return true
            case .toLearn: return !known.contains(point.id) && !inReview(point.id)
            case .inReview: return inReview(point.id)
            case .known: return known.contains(point.id)
            }
        }
        let ranks: [Int]
        switch order {
        case .frequent: ranks = kept.map { -pages[$0.id, default: 0] }
        case .level: ranks = kept.map { GrammarBook.levels.firstIndex(of: $0.level) ?? GrammarBook.levels.count }
        case .kana: ranks = kept.map { Self.kanaRanks[$0.id] ?? .max }
        }
        return kept.indices.sorted { (ranks[$0], $0) < (ranks[$1], $1) }.map { kept[$0] }
    }

    /// L'identifiant est la lecture en lettres latines (`te-kudasai`) : il donne l'ordre あいうえお sans champ de plus.
    /// Un mot français ou un numéro en fin d'identifiant distingue deux emplois (`ga-mais`, `nj-tara-2`) : il ne se lit pas.
    private static let kanaRanks: [String: Int] = {
        let kana = GrammarBook.shared.points.map { (id: $0.id, reading: reading($0.id)) }
        let sorted = kana.sorted { $0.reading.compare($1.reading, locale: Locale(identifier: "ja_JP")) == .orderedAscending }
        return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.id, $0) })
    }()

    static func reading(_ id: String) -> String {
        let notes: Set<Substring> = ["nj", "cours", "etat", "mais", "but", "interdit", "indirect", "cause", "critique", "regle"]
        // « nn » est ん devant な, に, ぬ, ね ou の ; sans l'apostrophe, il serait lu っ.
        let latin = id.split(separator: "-").filter { !notes.contains($0) && Int($0) == nil }.joined().replacingOccurrences(of: "nn", with: "n'n")
        return latin.applyingTransform(.latinToHiragana, reverse: false) ?? id
    }
}

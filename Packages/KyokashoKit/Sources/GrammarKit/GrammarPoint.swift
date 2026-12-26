// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Une fiche : **un sens** d'une tournure. L'identifiant n'est jamais réutilisé, les cartes de révision s'y rattachent.
public struct GrammarPoint: Codable, Identifiable, Hashable, Sendable {
    public struct Example: Codable, Hashable, Sendable {
        public let ja, fr: String
    }

    public let id: String
    public let title: String
    /// Indicatif : il n'y a plus de liste officielle depuis 2010.
    public let level: String
    public let meaning: String
    public let construction: String
    public let explanation: String
    public let trap: String
    public let close: [String]
    public let examples: [Example]
    /// Motifs de `GrammarPattern`. Vide : la fiche se lit, mais n'est pas cherchée dans les livres.
    let patterns: [String]
    /// Phrases voisines où le point ne doit pas être trouvé ; les exemples, eux, doivent l'être (tests).
    let avoided: [String]
    /// Faux pour une fiche qui se lit sans être cherchée dans les livres (deux sens écrits pareil).
    public var isSearched: Bool { !patterns.isEmpty }
}

/// Le recueil embarqué et son repérage.
public struct GrammarBook: Sendable {
    public struct Match: Hashable, Sendable {
        public let point: String
        /// Phrase entière, sans saut de ligne, et zone de la tournure dans cette phrase (index UTF-16).
        public let sentence: String
        public let range: NSRange
    }

    public static let levels = ["N5", "N4", "N3", "N2", "N1"]
    /// Une fiche mal écrite est arrêtée par les tests ; le recueil fait partie de l'app.
    public static let shared = GrammarBook(points: Self.load())

    public let points: [GrammarPoint]
    private let byId: [String: GrammarPoint]
    private let patterns: [(id: String, pattern: GrammarPattern)]

    init(points: [GrammarPoint]) {
        self.points = points
        byId = Dictionary(points.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        patterns = points.flatMap { point in point.patterns.compactMap(GrammarPattern.init).map { (point.id, $0) } }
    }

    private static func load() -> [GrammarPoint] {
        guard let url = Bundle.module.url(forResource: "points", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GrammarPoint].self, from: data)) ?? []
    }

    public func point(_ id: String) -> GrammarPoint? { byId[id] }

    /// Points trouvés dans un texte de page, dans l'ordre de lecture ; une phrase ne donne un point qu'une fois.
    public func matches(in text: String, _ tokens: (String) -> [MeCab.Token]) -> [Match] {
        Self.sentences(text).flatMap { sentence -> [Match] in
            let words = tokens(sentence)
            guard !words.isEmpty else { return [] }
            let surfaces = Set(words.map(\.surface)), lemmas = Set(words.map(\.lemma))
            var seen: Set<String> = []
            return patterns.compactMap { id, pattern in
                guard !seen.contains(id), pattern.canMatch(surfaces: surfaces, lemmas: lemmas), let range = pattern.matches(in: words).first else { return nil }
                seen.insert(id)
                let first = words[range.lowerBound].range, last = words[range.upperBound - 1].range
                return Match(point: id, sentence: sentence, range: NSRange(location: first.location, length: NSMaxRange(last) - first.location))
            }
        }
    }

    /// Phrases d'une page. Les lignes coupent les phrases : elles sont recollées ; une ligne vide sépare deux paragraphes.
    static func sentences(_ text: String) -> [String] {
        var out: [String] = [], current = ""
        func close() {
            let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
            // Un titre ou une cellule de tableau n'est pas une phrase.
            if sentence.count >= 6 { out.append(sentence) }
            current = ""
        }
        var newlines = 0
        for character in text {
            if character.isNewline {
                newlines += 1
                if newlines == 2 { close() }
                continue
            }
            newlines = 0
            current.append(character)
            if "。！？!?".contains(character) || current.count > 200 { close() }
        }
        close()
        return out
    }
}

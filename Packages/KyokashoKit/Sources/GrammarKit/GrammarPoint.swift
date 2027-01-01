// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Une fiche : **un sens** d'une tournure. L'identifiant n'est jamais réutilisé, les cartes de révision s'y rattachent.
public struct GrammarPoint: Codable, Identifiable, Hashable, Sendable {
    public struct Example: Codable, Hashable, Sendable {
        public let ja, fr: String
        /// Début et fin de la tournure, en caractères, quand la fiche les donne ; sinon l'app la retrouve par ses motifs.
        private let mark: [Int]?
        public var marked: Range<Int>? { mark.flatMap { $0.count == 2 && $0[0] >= 0 && $0[0] < $0[1] && $0[1] <= ja.count ? $0[0]..<$0[1] : nil } }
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
    static let translatedPrefix = "nj-"
    /// Fiche traduite et adaptée de la base du NINJAL : sa licence demande de le dire.
    public var isTranslated: Bool { id.hasPrefix(Self.translatedPrefix) }
}

/// Le recueil embarqué et son repérage.
public struct GrammarBook: Sendable {
    public struct Match: Codable, Hashable, Sendable {
        public let point: String
        /// Phrase entière, sans saut de ligne, et zone de la tournure dans cette phrase (index UTF-16).
        public let sentence: String
        public let range: NSRange
    }

    public static let levels = ["N5", "N4", "N3", "N2", "N1"]
    /// Le recueil écrit pour l'app, puis les fiches traduites du NINJAL. Celles-ci sont rangées dans le paquet par `build_ipa.sh`, jamais
    /// dans le dépôt : sans elles, `loadError` reste vide et le recueil est plus court ; illisibles, l'app le signale.
    public static let shared = GrammarBook(points: Self.load() + translated.points)
    public static var loadError: Error? { translated.error }
    private static let translated: (points: [GrammarPoint], error: Error?) = {
        guard let url = Bundle.main.url(forResource: "fiches-ninjal", withExtension: "json") else { return ([], nil) }
        do { return (try read(Data(contentsOf: url)), nil) } catch { return ([], error) }
    }()

    static func read(_ data: Data) throws -> [GrammarPoint] { try JSONDecoder().decode([GrammarPoint].self, from: data) }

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
        return (try? read(data)) ?? []
    }

    public func point(_ id: String) -> GrammarPoint? { byId[id] }

    /// Points nommés dans une question (« わけだ et はずだ »), dont aucune phrase ne se sert. `run` : un morceau de japonais ; une forme de deux
    /// signes, trop courante, doit être tout le morceau.
    public func named(in run: String) -> [GrammarPoint] {
        let run = run.filter { $0 != "〜" && $0 != "～" }
        var found: [(point: GrammarPoint, form: String)] = []
        for point in points {
            // « 〜そう (apparence) » : la précision entre parenthèses ne s'écrit pas dans une question.
            let forms = point.title.prefix { $0 != " " }.split(separator: "・").map { form in form.filter { $0 != "〜" } }
            let named = forms.filter { $0 == run && $0.count > 1 || $0.count > 2 && run.contains($0) }
            if let form = named.max(by: { $0.count < $1.count }) { found.append((point, form)) }
        }
        return found.filter { one in !found.contains { $0.form != one.form && $0.form.contains(one.form) } }.map { $0.point }
    }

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

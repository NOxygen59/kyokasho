// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Explications en japonais de la 日本語文型データベース (NINJAL, CC BY 4.0), par fiche. L'extrait est rangé dans l'app par
/// `build_ipa.sh` (`tools/build_official_grammar.py`), jamais dans le dépôt : sans lui, les fiches se lisent comme avant.
public struct OfficialGrammar: Sendable {
    public struct Sense: Decodable, Hashable, Sendable {
        public struct Form: Decodable, Hashable, Sendable {
            public let form: String
            let examples: [String]
        }

        public let title, usage, notes, style: String
        public let forms: [Form]

        /// Un exemple de chaque construction, puis les autres : le premier montré n'est jamais perdu dans la liste.
        public var examples: [Example] {
            let lists = forms.map { $0.examples.map(Example.init) }
            return lists.compactMap(\.first) + lists.flatMap { $0.dropFirst() }
        }
    }

    /// Une phrase et sa tournure, en caractères : la base l'entoure de ｛｝, parfois en deux morceaux (あまりの…に).
    public struct Example: Hashable, Sendable {
        public let text: String
        public let mark: Range<Int>?

        init(_ marked: String) {
            var text = "", first: Int?, last = 0
            for character in marked {
                switch character {
                case "｛": first = first ?? text.count
                case "｝": last = text.count
                default: text.append(character)
                }
            }
            self.text = text
            mark = first.flatMap { $0 < last ? $0..<last : nil }
        }
    }

    private let points: [String: [Sense]]

    public init(_ data: Data) throws { points = try JSONDecoder().decode([String: [Sense]].self, from: data) }
    public init() { points = [:] }

    public subscript(_ point: String) -> [Sense] { points[point] ?? [] }
}

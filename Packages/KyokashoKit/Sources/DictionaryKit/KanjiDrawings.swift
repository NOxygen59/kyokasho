// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Tracés et composants des kanji, tirés de KanjiVG par `tools/build_kanji_strokes.py`. Une ligne par kanji : le fichier (6 Mo) n'est
/// jamais décodé en entier, seule la ligne cherchée l'est. À ouvrir avec `Data(contentsOf:options: .mappedIfSafe)`.
public struct KanjiDrawings: Sendable {
    public struct Part: Hashable, Sendable {
        /// Tel qu'il est dessiné dans le kanji (⻏), et le kanji qu'il est (邑) : le même, le plus souvent.
        public let shown: String, kanji: String
    }

    public struct Drawing: Equatable, Sendable {
        public let parts: [Part]
        /// Tracés SVG, dans l'ordre d'écriture, sur une case de 109 × 109.
        public let strokes: [String]
    }

    private let data: Data
    var raw: Data { data }

    public init(_ data: Data) { self.data = data }

    public func drawing(of character: String) -> Drawing? {
        // « \n部\t » : la première ligne du fichier est le crédit, chaque kanji a donc un retour à la ligne avant lui.
        guard character.count == 1, let start = data.range(of: Data("\n\(character)\t".utf8))?.upperBound else { return nil }
        let line = String(decoding: data[start..<(data[start...].firstIndex(of: 0x0A) ?? data.endIndex)], as: UTF8.self)
        let fields = line.components(separatedBy: "\t")
        guard fields.count == 2, !fields[1].isEmpty else { return nil }
        let parts = fields[0].split(separator: " ").map { Part(shown: String($0.prefix(1)), kanji: String($0.suffix(1))) }
        return Drawing(parts: parts, strokes: fields[1].components(separatedBy: "|"))
    }
}

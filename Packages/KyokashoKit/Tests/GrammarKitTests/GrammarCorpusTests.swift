// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import MorphologyKit
import OCRKit
import XCTest
@testable import GrammarKit

/// Mesure du repérage sur de vrais textes, hors du dépôt : `KYOKASHO_UNIDIC` (dictionnaire) et `KYOKASHO_GRAMMAR` (dossier
/// avec `livre.json`, pages OCR d'un livre, et `phrases.json`, liste de phrases). Écrit `trouve.tsv` à relire à la main.
final class GrammarCorpusTests: XCTestCase {
    func testWritesEveryMatchForReview() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let unidic = environment["KYOKASHO_UNIDIC"], let folder = environment["KYOKASHO_GRAMMAR"] else { throw XCTSkip("corpus absent") }
        let root = URL(fileURLWithPath: folder), mecab = try MeCab(dictionary: URL(fileURLWithPath: unidic)), book = GrammarBook.shared
        if let sentences = environment["KYOKASHO_GRAMMAR_TOKENS"] {
            // Pour écrire un motif : comment MeCab voit chaque phrase.
            let lines = sentences.split(separator: "/").map { sentence in
                mecab.tokens(String(sentence)).map { "\($0.surface)<\($0.lemma)>{\($0.pos.joined(separator: "-")):\($0.form)}" }.joined(separator: " ")
            }
            return try lines.joined(separator: "\n").write(to: root.appendingPathComponent("mots.txt"), atomically: true, encoding: .utf8)
        }
        var rows: [String] = []
        func add(_ text: String, _ source: String) {
            for match in book.matches(in: text, mecab.tokens) {
                let s = match.sentence as NSString
                rows.append([match.point, source, s.replacingCharacters(in: match.range, with: "【\(s.substring(with: match.range))】")].joined(separator: "\t"))
            }
        }
        let pages = try JSONDecoder().decode([OCRPage].self, from: Data(contentsOf: root.appendingPathComponent("livre.json")))
        for (index, page) in pages.enumerated() { add(OCRLayout.plainText(page), "p\(index)") }
        for sentence in try JSONDecoder().decode([String].self, from: Data(contentsOf: root.appendingPathComponent("phrases.json"))) { add(sentence, "ex") }
        try rows.joined(separator: "\n").write(to: root.appendingPathComponent("trouve.tsv"), atomically: true, encoding: .utf8)
    }
}

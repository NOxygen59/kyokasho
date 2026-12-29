// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Recette 1.8.6 (141) : une fiche de kanji ne montre que ce qui sert à apprendre.
final class KanjiFactsTests: XCTestCase {
    func testOnlyUsefulFactsAreShown() {
        let kanjidic = ["four_corner": "1043.0", "deroo": "2648", "skip": "4-4-1", "heisig": "457", "strokes": "4", "grade": "1", "jlpt": "3", "freq": "512"]
        XCTAssertEqual(KanjiFacts.line(in: [kanjidic]), "4 traits · primaire, année 1 · 512ᵉ plus fréquent")
        let page = GlossaryRenderer().page(kanji: KanjiResult(character: "天", entries: [
            .init(dictionaryTitle: "KANJIDIC", onyomi: ["テン"], kunyomi: ["あめ"], meanings: ["heavens"], stats: kanjidic, tags: [])], frequencies: []))
        for hidden in ["four_corner", "1043.0", "deroo", "2648", "4-4-1", "heisig", "JLPT"] { XCTAssertFalse(page.contains(hidden), hidden) }
        XCTAssertTrue(page.contains("primaire, année 1"))
    }

    func testTheFirstDictionaryThatAnswersWins() {
        XCTAssertEqual(KanjiFacts.line(in: [["grade": ""], ["Grade": "8"], ["grade": "2"]]), "collège")
        XCTAssertEqual(KanjiFacts.line(in: [["deroo": "1", "strokes": "1", "freq": "1"]]), "1 trait · le plus fréquent")
        XCTAssertEqual(KanjiFacts.line(in: [["deroo": "1", "grade": "?"]]), "")
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Recette 1.8.6 (141) : une fiche de kanji ne montre que ce qui sert à apprendre.
final class KanjiFactsTests: XCTestCase {
    func testOnlyUsefulFactsAreShown() {
        let kanjidic = ["four_corner": "1043.0", "deroo": "2648", "skip": "4-4-1", "heisig": "457", "strokes": "4", "grade": "1", "jlpt": "4", "freq": "512"]
        XCTAssertEqual(KanjiFacts.useful(in: [kanjidic]).map(\.value), ["4", "primaire, année 1", "ancien niveau 4", "512ᵉ"])
        let page = GlossaryRenderer().page(kanji: KanjiResult(character: "天", entries: [
            .init(dictionaryTitle: "KANJIDIC", onyomi: ["テン"], kunyomi: ["あめ"], meanings: ["heavens"], stats: kanjidic, tags: [])], frequencies: []))
        for hidden in ["four_corner", "1043.0", "deroo", "2648", "4-4-1", "heisig"] { XCTAssertFalse(page.contains(hidden), hidden) }
        XCTAssertTrue(page.contains("primaire, année 1"))
    }

    func testTheFirstDictionaryThatAnswersWins() {
        XCTAssertEqual(KanjiFacts.useful(in: [["grade": ""], ["Grade": "8"], ["grade": "2"]]).map(\.value), ["collège"])
        XCTAssertEqual(KanjiFacts.useful(in: [["deroo": "1"]]), [])
    }
}

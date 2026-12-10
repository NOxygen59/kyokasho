// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

/// PLAN-CHAT-LIVRE-001, E1 : pages demandées au chat du livre.
final class BookChatPagesTests: XCTestCase {
    func testRealQuestionFromNOxygen59() {
        // Chat réel du 10/12/2026 : seule la p. 53 était lue.
        let question = "Tu peux m'expliquer le concept des escaliers, j'ai loupé les cours de la page 53 a la 54 stp"
        XCTAssertEqual(BookChatPages.labels(in: question), ["53", "54"])
    }

    func testRangesAndLists() {
        XCTAssertEqual(BookChatPages.labels(in: "de la page 53 à la 54"), ["53", "54"])
        XCTAssertEqual(BookChatPages.labels(in: "pages 53-55"), ["53", "54", "55"])
        XCTAssertEqual(BookChatPages.labels(in: "p. 53–54"), ["53", "54"])
        XCTAssertEqual(BookChatPages.labels(in: "pages 53 et 54"), ["53", "54"])
        XCTAssertEqual(BookChatPages.labels(in: "p. 53, 54 et 60"), ["53", "54", "60"])
        XCTAssertEqual(BookChatPages.labels(in: "de la page 12 jusqu'à la page 14"), ["12", "13", "14"])
        XCTAssertEqual(BookChatPages.labels(in: "page 7 et page 9"), ["7", "9"])
        XCTAssertEqual(BookChatPages.labels(in: "p.18"), ["18"])
    }

    func testNoPageWithoutPageWord() {
        XCTAssertEqual(BookChatPages.labels(in: "une marche de 20 à 30 cm"), [])
        XCTAssertEqual(BookChatPages.labels(in: "Sur la page 25, je comprends pas l'ALC"), ["25"])
        XCTAssertEqual(BookChatPages.labels(in: "page 25 et le sol ?"), ["25"])
    }

    func testRomanLabels() {
        XCTAssertEqual(BookChatPages.labels(in: "page iii et iv"), ["iii", "iv"])
        // Un mot après un numéro arabe n'est pas un chiffre romain.
        XCTAssertEqual(BookChatPages.labels(in: "page 3 a mis du temps"), ["3"])
    }

    func testInvertedOrHugeRangeIsTwoPages() {
        XCTAssertEqual(BookChatPages.labels(in: "page 54 à 53"), ["54", "53"])
        XCTAssertEqual(BookChatPages.labels(in: "page 1 à 900"), ["1", "900"])
    }

    func testMappingToIndexesUsesLabels() {
        // Livre dont la page affichée « 53 » est à l'index 60 (pages liminaires).
        let label: (Int) -> String = { String($0 - 7) }
        XCTAssertEqual(BookChatPages.pages(in: "page 53 à la 54", pageCount: 100, label: label), [60, 61])
        XCTAssertEqual(BookChatPages.pages(in: "page 500", pageCount: 100, label: label), [])
    }
}

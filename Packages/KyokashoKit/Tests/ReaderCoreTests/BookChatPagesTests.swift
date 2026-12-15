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

    func testInvertedRangeIsTwoPagesAndHugeRangeIsCapped() {
        XCTAssertEqual(BookChatPages.labels(in: "page 54 à 53"), ["54", "53"])
        XCTAssertEqual(BookChatPages.labels(in: "page 1 à 900"), (1...20).map(String.init))
        // Borne haute énorme : le parcours s'arrête au plafond (sinon des milliards de tours).
        XCTAssertEqual(BookChatPages.labels(in: "page 1 à 9000000000000000000").count, 20)
    }

    /// Revue Codex B1 : pages introuvables, plafond et demande explicite toujours signalés.
    func testRequestKeepsEverythingVisible() {
        let label: (Int) -> String = { String($0 + 1) }
        let huge = BookChatPages.request(in: "page 1 à 900", pageCount: 1000, label: label)
        XCTAssertEqual(huge.pages, [0, 1, 2, 3])
        XCTAssertTrue(huge.truncated)
        let five = BookChatPages.request(in: "pages 10 à 14", pageCount: 100, label: label)
        XCTAssertEqual(five.pages, [9, 10, 11, 12])
        XCTAssertTrue(five.truncated)
        let unknown = BookChatPages.request(in: "page 500 et 3", pageCount: 100, label: label)
        XCTAssertEqual(unknown, .init(explicit: true, pages: [2], missing: ["500"], truncated: false))
        let none = BookChatPages.request(in: "page 500", pageCount: 100, label: label)
        XCTAssertTrue(none.explicit)
        XCTAssertEqual(none.pages, [])
        XCTAssertFalse(BookChatPages.request(in: "et le sol ?", pageCount: 100, label: label).explicit)
    }

    func testMappingToIndexesUsesLabels() {
        // Livre dont la page affichée « 53 » est à l'index 60 (pages liminaires).
        let label: (Int) -> String = { String($0 - 7) }
        XCTAssertEqual(BookChatPages.pages(in: "page 53 à la 54", pageCount: 100, label: label), [60, 61])
        XCTAssertEqual(BookChatPages.pages(in: "page 500", pageCount: 100, label: label), [])
    }

    /// Relecture GLM (1.6.9) : « pi » n'est pas un renvoi de page ; « p18 », « p. iv » et « page iv » le restent.
    func testPiIsNotAPage() {
        XCTAssertEqual(BookChatPages.labels(in: "c'est quoi pi ?"), [])
        XCTAssertEqual(BookChatPages.labels(in: "que vaut pi au carré, p. 5 et pi ?"), ["5"])
        XCTAssertEqual(BookChatPages.labels(in: "voir p18"), ["18"])
        XCTAssertEqual(BookChatPages.labels(in: "voir p 18"), ["18"])
        XCTAssertEqual(BookChatPages.labels(in: "voir p. iv et page ix"), ["iv", "ix"])
    }
}

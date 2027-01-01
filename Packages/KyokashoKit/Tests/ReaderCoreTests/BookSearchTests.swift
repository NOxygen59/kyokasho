// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class BookSearchTests: XCTestCase {
    private let book = BookSearch([
        (0, "材料の種類と特徴。\n\n種類によって性質が違う。High resolution"),
        (1, "壁の種類。\n\n遮音性能は壁の質量で決まる。\n\n吸音材を貼る。"),
        (2, "床暖房には種類がある。\n\n温水式と電気式。"),
        (3, "バスとトイレ"),
    ])

    func testARareWordBeatsACommonOne() {
        XCTAssertEqual(book.hits(for: "種類 遮音 壁", limit: 3).first?.page, 1)
        XCTAssertEqual(book.hits(for: "床暖房の種類は何ですか", limit: 3).first?.page, 2, "les mots se trouvent aussi dans une phrase japonaise")
    }

    func testAForeignWordIsComparedWhole() {
        XCTAssertEqual(book.hits(for: "Comment poser le sol ? solution", limit: 3), [], "« solution » n'est pas dans « resolution »")
        XCTAssertEqual(book.hits(for: "RESOLUTION", limit: 3).map(\.page), [0])
    }

    func testAMissingCompoundFindsItsNeighbours() {
        let hits = book.hits(for: "防遮音壁", limit: 3)
        XCTAssertEqual(hits.first?.page, 1)
        XCTAssertEqual(hits.first?.isClear, false, "un morceau ne suffit pas")
        XCTAssertEqual(book.hits(for: "遮音 壁 吸音", limit: 1).first?.isClear, true)
    }

    func testVoicedKanaStayDistinct() { XCTAssertEqual(book.hits(for: "ハス", limit: 3), []) }

    func testThePassageStaysShortAndHoldsTheWord() {
        let long = BookSearch([(4, String(repeating: "あ", count: 2_000) + "消失点" + String(repeating: "い", count: 2_000)), (5, "短い。\n\n消失点は目の高さ。\n\n次。")])
        let hits = long.hits(for: "消失点", limit: 2)
        XCTAssertEqual(hits.count, 2)
        XCTAssertTrue(hits.allSatisfy { $0.text.contains("消失点") && $0.text.count <= 700 })
        let last = BookSearch([(6, String(repeating: "あ", count: 900) + "\n\n遮音")]).hits(for: "遮音", limit: 1).first?.text
        XCTAssertEqual(last?.hasSuffix("\n\n遮音"), true, "le paragraphe d'avant ne chasse pas le mot")
        XCTAssertEqual(last?.count, 700)
        let full = BookSearch([(7, "う\n\n" + String(repeating: "あ", count: 697) + "遮音")]).hits(for: "遮音", limit: 1).first?.text
        XCTAssertEqual(full?.hasSuffix("遮音"), true, "une seule place libre : rien n'est mis devant")
        XCTAssertEqual(hits.first { $0.page == 5 }?.text, "短い。\n\n消失点は目の高さ。\n\n次。")
    }
}

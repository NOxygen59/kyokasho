// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import GrammarKit

final class GrammarFilterTests: XCTestCase {
    private let points = GrammarBook.shared.points

    private func ids(_ filter: GrammarFilter, pages: [String: Int] = [:], known: Set<String> = [], review: Set<String> = []) -> [String] {
        filter.apply(to: points, pages: pages, known: known, inReview: review.contains).map(\.id)
    }

    func testNoFilterKeepsEveryEntryFromN5ToN1() {
        let filter = GrammarFilter()
        XCTAssertFalse(filter.isActive)
        let kept = filter.apply(to: points, pages: [:], known: [], inReview: { _ in false })
        XCTAssertEqual(kept.count, points.count)
        XCTAssertEqual(kept.first?.level, "N5")
        XCTAssertEqual(kept.last?.level, "N1")
    }

    func testSeveralLevelsAtOnce() {
        let kept = GrammarFilter(levels: ["N2", "N1"]).apply(to: points, pages: [:], known: [], inReview: { _ in false })
        XCTAssertEqual(Set(kept.map(\.level)), ["N2", "N1"])
        XCTAssertEqual(kept.count, points.filter { ["N2", "N1"].contains($0.level) }.count)
        for level in GrammarBook.levels { XCTAssertFalse(ids(GrammarFilter(levels: [level])).isEmpty, level) }
    }

    /// « À apprendre » : ni connue, ni déjà en carte. Une fiche connue et en carte se trouve dans les deux autres états.
    func testStatus() {
        let known: Set = ["tai", "kara"], review: Set = ["kara", "ba"]
        XCTAssertEqual(Set(ids(GrammarFilter(status: .known), known: known, review: review)), known)
        XCTAssertEqual(Set(ids(GrammarFilter(status: .inReview), known: known, review: review)), review)
        let left = ids(GrammarFilter(status: .toLearn), known: known, review: review)
        XCTAssertEqual(left.count, points.count - 3)
        XCTAssertTrue(Set(left).isDisjoint(with: known.union(review)))
    }

    func testOrders() {
        XCTAssertEqual(Array(ids(GrammarFilter(order: .frequent), pages: ["beki": 9, "tai": 4]).prefix(2)), ["beki", "tai"])
        let kana = ids(GrammarFilter(order: .kana))
        let picked = ["amari", "kagiri", "shika-nai", "tai", "nagara", "hodo", "wake-da"]
        XCTAssertEqual(kana.filter(picked.contains), picked)
        XCTAssertEqual(kana.count, points.count)
        XCTAssertLessThan(kana.firstIndex(of: "ga-mais")!, kana.firstIndex(of: "gachi")!, "« mais » est une note, pas une lecture")
    }

    func testIdentifiersReadAsKana() {
        for (id, kana) in ["te-kudasai": "てください", "ga-mais": "が", "nj-tara-ta-2": "たらた", "nj-ikannikakawarazu": "いかんにかかわらず"] {
            XCTAssertEqual(GrammarFilter.reading(id), kana, id)
        }
    }
}

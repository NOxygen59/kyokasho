// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GrammarKit
import XCTest
@testable import StudyKit

final class StudyFilterTests: XCTestCase {
    private let points = GrammarBook.shared.points
    private var items: [StudyItem] { points.map(StudyItem.init) }

    private func ids(_ filter: StudyFilter, pages: [String: Int] = [:], known: Set<String> = [], review: Set<String> = []) -> [String] {
        filter.apply(to: items, pages: pages, isKnown: { known.contains($0.points[0].id) }, inReview: { review.contains($0.points[0].id) }).map { $0.points[0].id }
    }

    func testNoFilterKeepsEveryItemInItsOrder() {
        XCTAssertFalse(StudyFilter().isActive)
        XCTAssertEqual(ids(StudyFilter()), points.map(\.id))
    }

    /// « À apprendre » : ni connue, ni déjà en carte. Une fiche connue et en carte se trouve dans les deux autres états.
    func testStatus() {
        let known: Set = ["tai", "kara"], review: Set = ["kara", "ba"]
        XCTAssertEqual(Set(ids(StudyFilter(status: .known), known: known, review: review)), known)
        XCTAssertEqual(Set(ids(StudyFilter(status: .inReview), known: known, review: review)), review)
        let left = ids(StudyFilter(status: .toLearn), known: known, review: review)
        XCTAssertEqual(left.count, points.count - 3)
        XCTAssertTrue(Set(left).isDisjoint(with: known.union(review)))
    }

    func testOnlyWhatTheBooksContain() {
        XCTAssertTrue(StudyFilter(isInBooks: true).isActive)
        XCTAssertEqual(Set(ids(StudyFilter(isInBooks: true), pages: ["beki": 9, "tai": 4])), ["beki", "tai"])
    }

    func testOrders() {
        XCTAssertEqual(Array(ids(StudyFilter(order: .frequent), pages: ["beki": 9, "tai": 4]).prefix(2)), ["beki", "tai"])
        let kana = ids(StudyFilter(order: .kana))
        let picked = ["amari", "kagiri", "shika-nai", "tai", "nagara", "hodo", "wake-da"]
        XCTAssertEqual(kana.filter(picked.contains), picked)
        XCTAssertEqual(kana.count, points.count)
        XCTAssertLessThan(kana.firstIndex(of: "ga-mais")!, kana.firstIndex(of: "gachi")!, "« mais » est une note, pas une lecture")
    }

    /// Une leçon de manuel se range à sa lecture, sans « ～ » ni parenthèses.
    func testLessonsReadAsKana() {
        func lesson(_ title: String, _ reading: String) -> StudyLesson { StudyLesson(id: title, number: 1, title: title, reading: reading, page: 0, meaning: "", forms: [], notes: []) }
        let book = StudyBook(id: "livre", title: "", level: "N2", layout: nil, version: 1, hasWords: false, pages: [:], lessons: [], sentences: [])
        let items = [("～わけだ", ""), ("～以上（は）", "～いじょう（は）"), ("アげく", "")].map { StudyItem(lesson($0.0, $0.1), of: book, points: []) }
        XCTAssertEqual(StudyFilter(order: .kana).apply(to: items, pages: [:], isKnown: { _ in false }, inReview: { _ in false }).map(\.title), ["アげく", "～以上（は）", "～わけだ"])
        XCTAssertEqual(items[1].id, "livre/～以上（は）")
    }

    func testIdentifiersReadAsKana() {
        for (id, kana) in ["te-kudasai": "てください", "ga-mais": "が", "nj-tara-ta-2": "たらた", "nj-ikannikakawarazu": "いかんにかかわらず"] {
            XCTAssertEqual(StudyFilter.reading(id), kana, id)
        }
    }
}

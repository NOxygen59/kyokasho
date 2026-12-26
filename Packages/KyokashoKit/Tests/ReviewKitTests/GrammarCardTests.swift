// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReviewKit

final class GrammarCardTests: XCTestCase {
    private let now = Date()

    private func card(_ key: String, _ store: ReviewStore, fields: [String: String] = ["Mot": "x"]) throws -> StudyCard {
        StudyCard(deckId: try XCTUnwrap(store.decks().first?.id), templateId: try XCTUnwrap(store.templates().first?.id), key: key,
                  fields: fields, now: now)
    }

    /// Les mots déjà en attente ne repoussent pas la grammaire, et chacun garde sa limite du jour.
    func testGrammarHasItsOwnDailyLimit() throws {
        let store = try ReviewStore.inMemory()
        var settings = ReviewSettings()
        settings.newCardsPerDay = 5
        settings.newGrammarPerDay = 2
        try (0..<8).forEach { try store.add(card("mot\($0)|", store)) }
        try (0..<4).forEach { try store.add(card(GrammarCard.key("point\($0)"), store)) }
        XCTAssertEqual(try store.counts(settings: settings, now: now).new, 7)
        XCTAssertEqual(try store.counts(grammarOnly: true, settings: settings, now: now).new, 2)

        var seen: [Bool] = []
        while case .card(let next) = try store.next(settings: settings, now: now), seen.count < 20 {
            seen.append(GrammarCard.isGrammar(next))
            let (after, log) = try ReviewScheduler(settings: settings).review(next, grade: .easy, now: now)
            try store.record(after, log: log)
        }
        XCTAssertEqual(seen, [true, false, false, false, false, true, false])
        XCTAssertEqual(try store.counts(settings: settings, now: now).new, 0)
    }

    func testGrammarOnlySessionNeverShowsAWord() throws {
        let store = try ReviewStore.inMemory()
        try store.add(card("mot|", store))
        XCTAssertEqual(try store.next(grammarOnly: true, settings: ReviewSettings(), now: now), .done)
        let point = try store.add(card(GrammarCard.key("node"), store))
        XCTAssertEqual(try store.next(grammarOnly: true, settings: ReviewSettings(), now: now), .card(try XCTUnwrap(store.card(id: XCTUnwrap(point.id)))))
    }

    func testSentenceChangesAtEachReview() throws {
        let store = try ReviewStore.inMemory()
        let fields = GrammarCard.fields(title: "〜ので", meaning: "comme", construction: "phrase + ので", explanation: "e", trap: "p",
                                        sentences: [.init(ja: "A<b>ので</b>", translation: "a"), .init(ja: "B<b>ので</b>", translation: "b")])
        var point = try card(GrammarCard.key("node"), store, fields: fields)
        XCTAssertEqual(GrammarCard.shown(point)["Traduction"], "a")
        point.reps = 1
        XCTAssertEqual(GrammarCard.shown(point)["Phrase"], "B<b>ので</b>")
        point.reps = 2
        XCTAssertEqual(GrammarCard.shown(point)["Traduction"], "a")
        var word = try card("mot|", store, fields: ["Phrase": "x", "Phrase 2": "y"])
        word.reps = 1
        XCTAssertEqual(GrammarCard.shown(word)["Phrase"], "x")
    }

    func testTemplateShowsHighlightWithFurigana() {
        let template = NoteTemplate.japaneseGrammar
        XCTAssertNil(template.validationError)
        let sides = template.render(["Tournure": "〜ので", "Phrase": "熱[あつ]くなる<b>ので</b>", "Sens": "comme"])
        XCTAssertTrue(sides.front.contains("<ruby>熱<rt>あつ</rt></ruby>くなる<b>ので</b>"))
        XCTAssertFalse(sides.front.contains("comme"))
        XCTAssertTrue(sides.back.contains("comme"))
    }

    func testOldSettingsGetTheDefaultLimit() throws {
        XCTAssertEqual(try JSONDecoder().decode(ReviewSettings.self, from: Data(#"{"newCardsPerDay": 8}"#.utf8)).newGrammarPerDay, 3)
    }
}

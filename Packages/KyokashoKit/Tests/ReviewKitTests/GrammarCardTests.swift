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

    /// Une tournure prise dans une liste n'a que son sens : sa carte est celle d'un mot, mais elle se révise avec la grammaire.
    func testAPatternFromAListIsGrammar() throws {
        let store = try ReviewStore.inMemory()
        var pattern = try card("に相違ない|", store)
        pattern.tags = ["kyokasho", GrammarCard.tag]
        pattern = try store.add(pattern)
        try store.add(card("mot|", store))
        var settings = ReviewSettings()
        (settings.newCardsPerDay, settings.newGrammarPerDay) = (1, 1)
        XCTAssertEqual(try store.counts(grammarOnly: true, settings: settings, now: now).new, 1)
        let (after, log) = try ReviewScheduler(settings: settings).review(pattern, grade: .easy, now: now)
        try store.record(after, log: log)
        XCTAssertEqual(try store.counts(settings: settings, now: now).new, 1, "elle compte dans la limite de la grammaire, pas dans celle des mots")
        XCTAssertFalse(GrammarCard.isGrammar(pattern))
    }

    func testSentenceChangesAtEachReview() throws {
        let store = try ReviewStore.inMemory()
        let fields = GrammarCard.fields(title: "〜ので", meaning: "comme", construction: "V~~ます~~ + ので", explanation: "e", trap: "p",
                                        sentences: [.init(ja: "A<b>ので</b>", translation: "a"), .init(ja: "B<b>ので</b>", translation: "b")])
        XCTAssertEqual(fields["Construction"], "V<s>ます</s> + ので", "La partie qui tombe est barrée, jamais entourée de ~~")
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

    func testMarkupKeepsHighlightAroundFurigana() {
        let html = GrammarCard.markup("壁が薄い場合は[注]補強", rubies: [(0..<1, "かべ"), (2..<3, "うす"), (4..<6, "ばあい"), (10..<12, "ほきょう")], mark: 5..<7)
        XCTAssertEqual(html, "壁[かべ]が 薄[うす]い<b> 場合[ばあい]は</b>［注］ 補強[ほきょう]")
        XCTAssertEqual(Furigana.ruby(html), "<ruby>壁<rt>かべ</rt></ruby>が<ruby>薄<rt>うす</rt></ruby>い<b><ruby>場合<rt>ばあい</rt></ruby>は</b>［注］<ruby>補強<rt>ほきょう</rt></ruby>")
        XCTAssertEqual(GrammarCard.markup("<b>&", rubies: [], mark: nil), "&lt;b&gt;&amp;")
    }

    /// La phrase d'un livre passe devant, sans toucher à la planification ; une deuxième la remplace.
    func testBookSentenceKeepsTheSchedule() throws {
        let store = try ReviewStore.inMemory(), key = GrammarCard.key("node")
        let sentence = { GrammarCard.Sentence(ja: $0, translation: "") }
        XCTAssertFalse(try store.putBookSentence(sentence("L"), source: "Livre · p. 3", documentId: "d", page: 2, key: key))
        let new = try store.add(card(key, store, fields: GrammarCard.fields(title: "t", meaning: "m", construction: "c", explanation: "e", trap: "p",
                                                                            sentences: [sentence("A"), sentence("B")])))
        let (reviewed, log) = try ReviewScheduler().review(new, grade: .good, now: now)
        try store.record(reviewed, log: log)
        XCTAssertTrue(try store.putBookSentence(sentence("L"), source: "Livre · p. 3", documentId: "d", page: 2, key: key))
        XCTAssertTrue(try store.putBookSentence(sentence("M"), source: "Livre · p. 5", documentId: "d", page: 4, key: key))
        let saved = try XCTUnwrap(store.card(key: key))
        XCTAssertEqual(["Phrase", "Phrase 2", "Phrase 3", "Sens"].map { saved.fields[$0] }, ["M", "A", "B", "m"])
        XCTAssertEqual(saved.sourcePage, 4)
        // Trois phrases sans livre : aucune des deux dernières, peut-être écrites à la main, n'est perdue. Un trou ne laisse pas de doublon.
        for (start, end) in [(["A", "B", "C"], ["L", "B", "C"]), (["A", "", "C"], ["L", "A", "C"])] {
            var card = saved
            for (name, value) in zip(["Phrase", "Phrase 2", "Phrase 3"], start) { card.fields[name] = value }
            card.fields["Source"] = ""
            try store.saveEdited(card)
            XCTAssertTrue(try store.putBookSentence(sentence("L"), source: "Livre", documentId: "d", page: 2, key: key))
            let after = try XCTUnwrap(store.card(key: key))
            XCTAssertEqual(["Phrase", "Phrase 2", "Phrase 3"].map { after.fields[$0] }, end)
            // Le livre n'est cité que sous sa phrase.
            XCTAssertEqual((0..<3).map { reps in var c = after; c.reps = reps; return GrammarCard.shown(c)["Source"] ?? "" }, ["Livre", "", ""])
        }
        // Une traduction corrigée à la main sans sa phrase n'est pas une place libre.
        var alone = saved
        for (name, value) in ["Phrase": "A", "Phrase 2": "", "Traduction 2": "à moi", "Phrase 3": "", "Traduction 3": "", "Source": ""] { alone.fields[name] = value }
        try store.saveEdited(alone)
        XCTAssertTrue(try store.putBookSentence(sentence("L"), source: "Livre", documentId: "d", page: 2, key: key))
        let after = try XCTUnwrap(store.card(key: key))
        XCTAssertEqual(["Phrase", "Phrase 2", "Traduction 3"].map { after.fields[$0] }, ["L", "A", "à moi"])
        XCTAssertEqual(saved.reps, 1)
        XCTAssertEqual(saved.due.timeIntervalSince1970, reviewed.due.timeIntervalSince1970, accuracy: 1)
    }

    func testOldSettingsGetTheDefaultLimit() throws {
        XCTAssertEqual(try JSONDecoder().decode(ReviewSettings.self, from: Data(#"{"newCardsPerDay": 8}"#.utf8)).newGrammarPerDay, 3)
    }
}

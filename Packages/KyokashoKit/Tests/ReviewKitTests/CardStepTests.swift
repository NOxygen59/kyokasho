// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReviewKit

final class CardStepTests: XCTestCase {
    private func card(_ word: String, _ reading: String, state: MemoryState = .review, stability: Double = 0) -> StudyCard {
        var card = StudyCard(deckId: 1, templateId: 1, key: StudyCard.key(expression: word, reading: reading), fields: ["Mot": word, "Lecture": reading])
        card.state = state
        card.stability = stability
        return card
    }

    func testTheQuestionGetsHarderAsTheMemoryHolds() {
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", state: .new), writes: true), .recognize)
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", stability: 6.9), writes: true), .recognize)
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", stability: 7), writes: true), .read)
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", stability: 29.9), writes: true), .read)
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", stability: 30), writes: true), .write)
    }

    /// Oubliée : la question la plus simple d'abord, même si le souvenir était solide.
    func testAForgottenCardStepsBack() {
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", state: .relearning, stability: 90), writes: true), .recognize)
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", state: .learning, stability: 90), writes: true), .recognize)
    }

    func testOnlyWhatTheWordAllowsIsAsked() {
        XCTAssertEqual(CardStep.steps(of: card("約束", "やくそく"), writes: true), [.recognize, .read, .write])
        XCTAssertEqual(CardStep.steps(of: card("約束", "やくそく"), writes: false), [.recognize, .read])
        XCTAssertEqual(CardStep.of(card("約束", "やくそく", stability: 300), writes: false), .read)
        XCTAssertEqual(CardStep.steps(of: card("ゆっくり", "ゆっくり"), writes: true), [.recognize], "rien à lire ni à écrire en kanjis")
        XCTAssertEqual(CardStep.of(card("ゆっくり", "ゆっくり", stability: 300), writes: true), .recognize)
        XCTAssertEqual(CardStep.steps(of: card("約束", ""), writes: true), [.recognize], "sans lecture, rien à vérifier")
        XCTAssertEqual(CardStep.steps(of: card("約束", "約束"), writes: true), [.recognize], "le mot répété n'est pas une lecture")
        XCTAssertEqual(CardStep.steps(of: card("約束", "　—"), writes: true), [.recognize], "un tiret n'est pas une lecture")
        XCTAssertEqual(CardStep.steps(of: card("人々", "ひとびと"), writes: true).count, 3)
        XCTAssertEqual(CardStep.steps(of: card("取り引き先", "とりひきさき"), writes: true).count, 3)
        XCTAssertEqual(CardStep.steps(of: card("東京都知事選挙", "とうきょうとちじせんきょ"), writes: true), [.recognize, .read], "sept cases ne tiennent pas sur une carte")
    }

    /// Une carte de grammaire pose toujours sa phrase.
    func testGrammarHasOneQuestion() {
        var grammar = card("約束", "やくそく", stability: 300)
        grammar.key = GrammarCard.key("n4-1")
        XCTAssertEqual(CardStep.steps(of: grammar, writes: true), [.recognize])
    }

    func testASentenceKeepsItsWord() {
        let sentence = CardSentence("A &amp; <b>約束</b>を忘れた。")
        XCTAssertEqual(sentence.text, "A & 約束を忘れた。")
        XCTAssertEqual(sentence.mark, 4..<6)
        XCTAssertTrue(sentence.rubies.isEmpty)
        XCTAssertNil(CardSentence("約束した。").mark)
        XCTAssertNil(CardSentence("<b></b>約束").mark)
        XCTAssertEqual(CardSentence("一<br>二").text, "一 二")
        XCTAssertEqual(CardSentence("").text, "")
        XCTAssertEqual(CardSentence("a < b").text, "a < b", "sans fermeture, ce n'est pas une balise")
    }

    /// Sans gras, l'app dit où est le mot (`WordExamples.place`) : la phrase nettoyée lui est donnée.
    func testAWordWithoutBoldIsLocated() {
        func locate(_ text: String) -> Range<String.Index>? { text.range(of: "書き上げた") }
        XCTAssertEqual(CardSentence("A &amp; やっと書き上げた。", locate: locate).mark, 7..<12)
        XCTAssertEqual(CardSentence("<b>本</b>を書き上げた。", locate: locate).mark, 0..<1, "le gras de la carte d'abord")
        XCTAssertNil(CardSentence("本を読んだ。", locate: locate).mark)
    }

    /// À l'étape « lire », rien dans la phrase ne donne la lecture demandée.
    func testTheSentenceNeverGivesTheReadingAway() {
        let ruby = CardSentence("<b><ruby>約束<rp>(</rp><rt>やくそく</rt><rp>)</rp></ruby></b>した。")
        XCTAssertEqual(ruby.text, "約束した。")
        XCTAssertTrue(ruby.asksReading)
        for given in ["<b>約束[やくそく]</b>した。", "<b>約束</b>（やくそく）した。", "<b>約束</b>&nbsp;（やくそく）した。", "<b>約束</b><br>（ やくそく ）した。", "<b>人々</b>　(ひとびと)が集まる。", "父の<b>しごと</b>を手伝う。", "約束した。"] {
            XCTAssertFalse(CardSentence(given).asksReading, given)
        }
        XCTAssertTrue(CardSentence("<b>約束</b>（大事）した。").asksReading, "une parenthèse ordinaire ne gêne pas")

        let twice = CardSentence("<b>約束</b>は約束だ、友よ。")
        let rubies = [(0..<2, "やくそく"), (3..<5, "やくそく"), (7..<8, "とも")].map { CardSentence.Ruby(range: $0.0, reading: $0.1) }
        XCTAssertEqual(twice.withoutAnswer(rubies).map(\.reading), ["とも"])
        let kanji = CardSentence("<b>約</b>束は約束だ。")
        XCTAssertEqual(kanji.withoutAnswer(Array(rubies.prefix(2))), [], "la lecture du mot entier donne celle du kanji")
    }

    /// L'aller-retour avec ce que les cartes de grammaire enregistrent.
    func testAGrammarSentenceKeepsItsReadings() {
        let text = "寝る前に本を読む。"
        let markup = GrammarCard.markup(text, rubies: [(0..<1, "ね"), (2..<3, "まえ"), (4..<5, "ほん"), (6..<7, "よ")], mark: 0..<4)
        let sentence = CardSentence(markup, furigana: true)
        XCTAssertEqual(sentence.text, text)
        XCTAssertEqual(sentence.mark, 0..<4)
        XCTAssertEqual(sentence.rubies.map(\.range), [0..<1, 2..<3, 4..<5, 6..<7])
        XCTAssertEqual(sentence.rubies.map(\.reading), ["ね", "まえ", "ほん", "よ"])
        let later = CardSentence(GrammarCard.markup("私は食べながら", rubies: [(0..<1, "わたし"), (2..<3, "た")], mark: 2..<7), furigana: true)
        XCTAssertEqual(later.text, "私は食べながら")
        XCTAssertEqual(later.mark, 2..<7)
        XCTAssertEqual(later.rubies.map(\.range), [0..<1, 2..<3])
        // Un crochet qui n'est pas une lecture reste du texte dans une carte de mot.
        XCTAssertEqual(CardSentence("[例] 約束").text, "[例] 約束")
    }

    /// La carte passe à la ligne toute seule : jamais au milieu d'un mot à lecture, ni juste avant une virgule.
    func testASentenceBreaksWhereJapaneseDoes() {
        let sentence = CardSentence("「<b>約束</b>」、だよっ。")
        let units = sentence.units([.init(range: 1..<3, reading: "やくそく"), .init(range: 3..<3, reading: "x"), .init(range: 9..<20, reading: "y")])
        XCTAssertEqual(units.map { $0.map(\.text).joined() }, ["「約束」、", "だ", "よっ。"])
        XCTAssertEqual(units[0].map(\.reading), ["", "やくそく", "", ""])
        XCTAssertEqual(units[0].map(\.isMarked), [false, true, false, false])
        XCTAssertEqual(CardSentence("").units([]), [])
        let bare = CardSentence("<b>約束</b>だ").units([])
        XCTAssertEqual(bare.flatMap { $0 }.map(\.isMarked), [true, true, false])
    }

    func testOnlyALoneShortMeaningStandsOnItsOwn() {
        XCTAssertEqual(CardMeaning.alone("<ol><li>manger</li></ol>"), "manger")
        XCTAssertEqual(CardMeaning.alone("promesse"), "promesse")
        XCTAssertNil(CardMeaning.alone("<ol><li>manger</li><li>vivre de</li></ol>"))
        XCTAssertNil(CardMeaning.alone("<ol><li>" + String(repeating: "a", count: 61) + "</li></ol>"))
        XCTAssertNil(CardMeaning.alone(""))
        XCTAssertEqual(CardMeaning.first("<ol><li>manger</li><li>vivre de</li></ol>"), "manger")
        XCTAssertEqual(CardMeaning.first(String(repeating: "a", count: 200))?.count, 81)
        XCTAssertNil(CardMeaning.first("<ol></ol>"))
    }

    /// Un français gardé vaut pour sa définition, pas pour un autre sens du même mot.
    func testAKeptMeaningFollowsItsDefinition() {
        let card = "<ol><li>bridge</li><li>span &amp; deck</li></ol>", kept = [(source: "edge; end", french: "bord"), (source: "span & deck; floor", french: "tablier"), (source: "bridge", french: "pont")]
        XCTAssertEqual(CardMeaning.kept(kept, for: card), "pont", "dans l'ordre de la carte")
        XCTAssertNil(CardMeaning.kept([kept[0]], for: card))
        XCTAssertEqual(CardMeaning.kept([kept[0]], for: "<ol><li>bord</li><li>edge</li></ol>"), "bord")
        XCTAssertNil(CardMeaning.kept(kept, for: ""))
        XCTAssertNil(CardMeaning.kept([(source: "to see to; to look after", french: "s'occuper de")], for: "<ol><li>to see</li></ol>"), "le début d'un autre sens")
        XCTAssertEqual(CardMeaning.kept([(source: "to see; to look at", french: "voir")], for: "<ol><li>to see</li></ol>"), "voir")
        XCTAssertEqual(CardMeaning.kept([(source: "to see; to look at", french: "voir")], for: "<ol><li>to see; to look at</li></ol>"), "voir")
    }

    func testAnEditedTemplateIsLeftAlone() {
        XCTAssertTrue(NoteTemplate.japaneseWord.isOriginal)
        XCTAssertTrue(NoteTemplate.japaneseGrammar.isOriginal)
        var mine = NoteTemplate.japaneseWord
        mine.name = "Autre nom"
        XCTAssertTrue(mine.isOriginal)
        mine.back += "<p>{{Notes}}</p>"
        XCTAssertFalse(mine.isOriginal)
    }

    /// Un réglage enregistré avant cette version : l'écriture est allumée.
    func testWritingIsOnByDefault() throws {
        XCTAssertTrue(try JSONDecoder().decode(ReviewSettings.self, from: Data("{\"retention\":0.9}".utf8)).asksWriting)
        var off = ReviewSettings()
        off.asksWriting = false
        XCTAssertFalse(try JSONDecoder().decode(ReviewSettings.self, from: JSONEncoder().encode(off)).asksWriting)
    }
}

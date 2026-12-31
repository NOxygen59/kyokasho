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

    /// À l'étape « lire », rien dans la phrase ne donne la lecture demandée. Au doute, la carte montre le mot seul.
    func testTheSentenceNeverGivesTheReadingAway() {
        func asks(_ html: String, _ word: String = "約束", _ reading: String = "やくそく") -> Bool { CardSentence(html) { $0.range(of: word) }.asksReading(reading) }
        let ruby = "<b><ruby>約束<rp>(</rp><rt>やくそく</rt><rp>)</rp></ruby></b>した。"
        XCTAssertEqual(CardSentence(ruby).text, "約束した。")
        XCTAssertTrue(asks(ruby))
        for given in ["<b>約束[やくそく]</b>した。", "<b>約束</b>（やくそく）した。", "<b>約束</b>&nbsp;（やくそく）した。", "<b>約束</b><br>（ やくそく ）した。",
                      "<b>約束</b>【やくそく】した。", "<b>約束</b>（やくそく、名詞）した。", "<b>約束</b>（名詞、やくそく）した。", "<b>約束</b> やくそく した。",
                      "<b>約束</b>／ヤクソク／した。", "父の<b>やくそく</b>を守る。", "はじめまして。"] {
            XCTAssertFalse(asks(given), given)
        }
        XCTAssertFalse(asks("<b>人々</b>　(ひとびと)が集まる。", "人々", "ひとびと"))
        XCTAssertFalse(asks("<b>食べ</b>（たべ）た。", "食べ", "たべる"))
        XCTAssertFalse(asks("<b>木</b>〈き〉を切る。", "木", "き"))
        XCTAssertFalse(asks("<b>猫</b>／ネコ／が寝ている。", "猫", "ねこ"))
        XCTAssertFalse(asks("<b>木</b>、き、を切る。", "木", "き"))
        XCTAssertFalse(asks("この漢字、<b>猫</b>はネコと読みます。", "猫", "ねこ"))
        XCTAssertFalse(asks("この漢字、<b>猫</b>はねこと読みます。", "猫", "ねこ"))
        XCTAssertFalse(asks("<b>食べた</b>はたべたとよみます。", "食べた", "たべる"))
        XCTAssertFalse(asks("<b>猫</b>はネコとも書く。", "猫", "ねこ"))
        XCTAssertTrue(asks("<b>木</b>を切るときは、危ない。", "木", "き"), "une lecture courte est partout")
        XCTAssertTrue(asks("<b>約束</b>（大事）した。"), "une parenthèse ordinaire ne gêne pas")
        XCTAssertTrue(asks("父は「<b>約束</b>だ」と言った。"))
    }

    /// Collé à un autre kanji ou à un chiffre, le mot fait peut-être partie d'un autre, qui se lit autrement : 出来る, 目立つ, 3人, 人々.
    func testOnlyTheWordItselfIsAsked() {
        for (text, word, reading) in [("準備が出<b>来る</b>まで", "来る", "くる"), ("目<b>立つ</b>色", "立つ", "たつ"), ("三<b>人</b>で行く", "人", "ひと"), ("3<b>人</b>で行く", "人", "ひと"),
                                      ("３<b>人</b>で行く", "人", "ひと"), ("<b>人</b>々が集まる", "人", "ひと"), ("<b>大人</b>気だ", "大人", "おとな"),
                                      ("<b>猫</b>と犬がいる", "犬", "いぬ"), ("<b>食堂</b>の食事", "食事", "しょくじ"), ("部屋に<b>入る</b>前に入れる", "入れる", "いれる")] {
            XCTAssertFalse(CardSentence(text) { $0.range(of: word) }.asksReading(reading), text)
        }
        XCTAssertTrue(CardSentence("毎朝<b>お茶</b>を飲む") { $0.range(of: "お茶") }.asksReading("おちゃ"))
        XCTAssertTrue(CardSentence("<b>食べる</b>時間") { $0.range(of: "食べる") }.asksReading("たべる"))
    }

    func testTheReadingIsHiddenWhereverTheWordComesBack() {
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
        let shared = [(source: "to examine; to see", french: "examiner"), (source: "to see", french: "voir")]
        XCTAssertEqual(CardMeaning.kept(shared, for: "<ol><li>to see</li></ol>"), "voir", "la définition exacte d'abord")
        XCTAssertNil(CardMeaning.kept([shared[0], (source: "to see; to meet", french: "rencontrer")], for: "<ol><li>to see</li></ol>"), "deux français possibles")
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

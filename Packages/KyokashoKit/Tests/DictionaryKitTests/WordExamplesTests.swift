// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Fenêtre à onglets (retours de la recette 1.8.6 (140)) : exemples à part, un dictionnaire à la fois, explication japonaise.
final class WordExamplesTests: XCTestCase {
    /// Forme de Jitendex.
    private let jitendex = #"[{"type":"structured-content","content":[{"tag":"ul","data":{"content":"glossary"},"content":{"tag":"li","content":"ceiling"}},{"tag":"div","data":{"content":"extra-info"},"content":{"tag":"div","content":{"tag":"div","data":{"content":"example-sentence"},"content":[{"tag":"div","data":{"content":"example-sentence-a"},"content":{"tag":"span","lang":"ja","content":["ハエは",{"tag":"ruby","content":["天井",{"tag":"rt","content":"てんじょう"}]},"を歩く。"]}},{"tag":"div","data":{"content":"example-sentence-b"},"content":"A fly walks."}]}}}]}]"#
    /// Forme du Wiktionnaire (« wty »).
    private let wiktionary = #"[{"type":"structured-content","content":[{"tag":"div","data":{"content":"preamble"},"content":"語源の説明"},{"tag":"ol","data":{"content":"glosses"},"content":[{"tag":"li","content":[{"tag":"div","content":["部屋の上部を仕切る面。",{"tag":"details","data":{"content":"details-entry-examples"},"content":[{"tag":"summary","content":"1 例"},{"tag":"div","data":{"content":"example-sentence"},"content":[{"tag":"div","data":{"content":"example-sentence-a"},"content":"天井が高い。"}]}]}]}]},{"tag":"li","content":"物の内部のいちばん高いところ。"}]},{"tag":"div","data":{"content":"backlink"},"content":"Wiktionary"}]}]"#

    private func term(_ definitions: [(String, String)], reading: String = "てんじょう") -> TermResult {
        TermResult(expression: "天井", reading: reading, matchedText: "天井", inflectionRules: [], definitions: definitions.map {
            .init(dictionaryId: 1, dictionaryTitle: $0.0, tags: [], termTags: [], rules: [], glossaryJSON: $0.1, score: 0, sequence: 0)
        }, frequencies: [], pitches: [], ipa: [])
    }

    func testExamplesOfEveryDictionaryOnceWithTheirSource() {
        let word = term([("Jitendex.org [2026-10-03]", jitendex), ("wty-ja-ja", wiktionary), ("Copie", jitendex)])
        let examples = WordExamples.examples(in: word)
        XCTAssertEqual(examples.map(\.text), ["ハエは天井を歩く。", "天井が高い。"])
        XCTAssertEqual(examples.map(\.source), ["Jitendex", "Japonais"])
        var renderer = GlossaryRenderer()
        renderer.rubies = { [((($0 as NSString).range(of: "高")), "たか")] }
        let html = renderer.page(examples: examples + [.book("天井が高い部屋。", source: "Ton livre · p. 3")], dictionaries: [])
        XCTAssertTrue(html.contains("てんじょう") && html.contains("A fly walks.") && html.contains("Ton livre · p. 3") && html.contains("data-def=\"e-2\""))
        XCTAssertEqual(html.components(separatedBy: ">たか<").count, 3, "la phrase du Wiktionnaire et celle du livre reçoivent leurs lectures")
        XCTAssertTrue(GlossaryRenderer().page(examples: [], dictionaries: []).contains("class=\"empty\""))
    }

    func testOneDictionaryAtATimeWithoutItsExamples() {
        let html = GlossaryRenderer().page(word: [term([("A", #"["plafond"]"#), ("Jitendex.org [x]", jitendex)]), term([("A", #"["autre"]"#)], reading: "あまい")],
                                           source: "Jitendex.org [x]", dictionaries: [])
        XCTAssertTrue(html.contains("ceiling") && html.contains("data-def=\"0-1\""), "le rang reste celui du mot : le mot gardé s'y pose")
        XCTAssertFalse(html.contains("plafond") || html.contains("A fly walks.") || html.contains("ハエ"))
        XCTAssertTrue(html.contains("data-term=\"天井\" data-reading=\"あまい\"") && html.contains("<span>autre</span>"))
    }

    func testJapaneseExplanationKeepsOnlyTheSenses() {
        let found = JapaneseExplanation.all(in: term([("Jitendex.org [x]", jitendex), ("wty-ja-ja", wiktionary), ("JMnedict [x]", #"["あまい","てんじょう"]"#),
                                                      ("wty-ja-zh", #"["天花板，房间的上面"]"#), ("Lectures", #"["てんじょう"]"#), ("JMdict (French) [x]", #"["plafond"]"#)]))
        XCTAssertEqual(found.map(\.text), ["部屋の上部を仕切る面。\n物の内部のいちばん高いところ。"])
        XCTAssertEqual(found.first?.dictionary, "Japonais")
        XCTAssertEqual(JapaneseExplanation.senses(jitendex), ["ceiling"], "résumé d'un autre mot trouvé")
    }

    func testBookSentences() {
        let page = "# 天井の種類\n\n天井が高い部屋は\n広く見える。壁は別。\n\n<table><tr><td>天井が低い。</td></tr></table>\n- **天井**を塗る。\n\n図 天井"
        XCTAssertEqual(WordExamples.sentences(in: page, with: "天井"), ["天井が高い部屋は広く見える。", "天井を塗る。"])
        XCTAssertEqual(WordExamples.sentences(in: page, with: ""), [])
        XCTAssertEqual(WordExamples.sentences(in: "壁を塗る。2.4mの天井とする。\n\n2.7mの天井もある。\n\n-5℃の天井裏。\n・**天井**は板。", with: "天井"),
                       ["2.4mの天井とする。", "2.7mの天井もある。", "-5℃の天井裏。", "天井は板。"], "une mesure reste entière")
        XCTAssertEqual(WordExamples.sentences(in: "- 壁\n- 天井を張る。\n2. 天井を塗る。\n床の\n# 題\n天井は白い。", with: "天井"), ["天井を張る。", "天井を塗る。", "天井は白い。"])
    }

    func testBookSentencesWithoutFigureLabels() {
        func found(_ text: String) -> [String] { WordExamples.sentences(in: text, with: "天井") }
        XCTAssertEqual(found("吊り戸車\nハンガーレール\n天井に吊る。"), ["天井に吊る。"])
        XCTAssertEqual(found("(a) キッチン\nダイニング\n① 天井を張る。\n※天井は別。\n図2 天井の種類\n天井は白い。"), ["天井を張る。", "天井は別。", "天井は白い。"])
        XCTAssertEqual(found("①は天井が高い。\n(a)、(b)とも天井が低い。"), ["①は天井が高い。", "(a)、(b)とも天井が低い。"])
        XCTAssertEqual(found("この住宅の広い居間\nの天井は高くする。"), ["この住宅の広い居間の天井は高くする。"])
        for text in ["①から天井を張る。", "①も天井に使う。", "①〜③は天井の図。", "①・②の天井は低い。", "①②とも天井が低い。", "図2に示す天井は白い。"] { XCTAssertEqual(found(text), [text]) }
        XCTAssertEqual(found("吊り戸車\nこの天井は高い。"), ["この天井は高い。"], "l'étiquette ne se colle pas")
        XCTAssertEqual(found("天井の高い広い居間を南側に設けた最近の住宅\nこの部分は明るい。"), ["天井の高い広い居間を南側に設けた最近の住宅この部分は明るい。"], "longue ligne : la phrase continue")
        XCTAssertEqual(found("① は天井が高い。"), ["① は天井が高い。"])
        XCTAssertEqual(found("一体式は輸送上、\n天井の大きさが\n制限される。"), ["一体式は輸送上、天井の大きさが制限される。"])
    }

    /// Une carte pose sa question sur ce mot : mieux vaut ne rien trouver qu'un autre mot.
    func testACardNeverPointsAtAnotherWord() {
        func found(_ word: String, _ text: String) -> String? { WordExamples.place(of: word, in: text).map { String(text[$0]) } }
        XCTAssertEqual(found("食べる", "食堂で食べた。"), "食べた")
        XCTAssertEqual(found("書き上げる", "やっと書き上げた。"), "書き上げた")
        XCTAssertEqual(found("出る", "車を出して、外に出た。"), "出た")
        XCTAssertEqual(found("お茶", "毎朝お茶を飲む。"), "お茶")
        XCTAssertEqual(found("人々", "人々が集まる。"), "人々")
        for (word, text) in [("食べる", "食堂で働く。"), ("着る", "駅に着いた。"), ("出る", "手紙を出した。"), ("上げる", "値段が上がった。"),
                             ("人", "人間は弱い。"), ("人", "人々が集まる。"), ("人々", "あの人は先生です。")] {
            XCTAssertNil(found(word, text), "\(word) dans \(text)")
        }
    }

    func testBookSentencesFindInflectedForms() {
        XCTAssertEqual(WordExamples.sentences(in: "壁を塗った後で乾かす。\n塗装は別の工程。\n白く塗られている。", with: "塗る"), ["壁を塗った後で乾かす。", "白く塗られている。"])
        XCTAssertEqual(WordExamples.sentences(in: "天井を高くする。\n高低差がある。", with: "高い"), ["天井を高くする。"])
        XCTAssertEqual(WordExamples.sentences(in: "住宅を見学する。\n上から見た図。", with: "見る"), ["上から見た図。"])
        XCTAssertEqual(WordExamples.sentences(in: "それは出来ない。\n冷温水が来ている。", with: "来る"), ["冷温水が来ている。"])
        XCTAssertEqual(WordExamples.sentences(in: "金具を付ける。\n汚れが付いた。\n色が付けば終わる。", with: "付く"), ["汚れが付いた。", "色が付けば終わる。"], "付ける est un autre verbe")
        XCTAssertEqual(WordExamples.sentences(in: "この本は読める。", with: "読む"), ["この本は読める。"], "読める n'est que « pouvoir lire »")
        XCTAssertEqual(WordExamples.sentences(in: "机を片付ける。\n机が片付いた。", with: "片付く"), ["机が片付いた。"], "composés compris")
        XCTAssertEqual(WordExamples.sentences(in: "箱に入れる。\n部屋に入って見る。", with: "入る"), ["部屋に入って見る。"])
        XCTAssertEqual(WordExamples.sentences(in: "壁を白く塗れば明るい。", with: "塗る"), ["壁を白く塗れば明るい。"])
        XCTAssertEqual(WordExamples.sentences(in: "これはすぐに終わる。", with: "すぐ"), ["これはすぐに終わる。"])
        // Un mot très court ne se reconnaît pas dans un plus long.
        XCTAssertEqual(WordExamples.sentences(in: "広い部屋と全部の壁。\nこの部は別にする。", with: "部"), ["この部は別にする。"])
        XCTAssertEqual(WordExamples.sentences(in: "サービスのよい店。\n木のイスを置く。", with: "イス"), ["木のイスを置く。"])
        XCTAssertEqual(WordExamples.sentences(in: "ガラスブロックの壁。", with: "ガラスブロック"), ["ガラスブロックの壁。"])
        XCTAssertFalse(WordExamples.canBeFound("もか"))
        XCTAssertTrue(WordExamples.canBeFound("ゆっくり") && WordExamples.canBeFound("塗る"))
    }

    func testShortNames() {
        XCTAssertEqual(DictionaryCatalog.shortName("JMdict (French) [2026-11-03]"), "JMdict français")
        XCTAssertEqual(DictionaryCatalog.shortName("Jitendex.org [2026-10-03]"), "Jitendex")
        XCTAssertEqual(DictionaryCatalog.shortName("Lexique du design d'intérieur (Wikipédia, Wiktionnaire)"), "Lexique du design d'intérieur")
        XCTAssertEqual(DictionaryCatalog.shortName("(x)"), "(x)")
    }
}

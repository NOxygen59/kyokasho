// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
import YomitanKit
@testable import DictionaryKit

/// Onglet « Formes ». Les listes sont écrites à la main, forme par forme : elles ne viennent pas de `LanguageTransformer`,
/// qui accepte aussi des formes fausses (avis de Codex du 26/12/2026).
final class ConjugationTests: XCTestCase {
    private typealias Kind = Conjugation.Kind

    private func forms(_ expression: String, _ reading: String, _ rules: String...) throws -> [Kind: Conjugation.Row] {
        let found = try XCTUnwrap(Conjugation(expression: expression, reading: reading, classes: rules), expression)
        return Dictionary(uniqueKeysWithValues: found.rows.map { ($0.kind, $0) })
    }

    /// 塗る en entier, comme dans les tables de Takoboto et de Mazii.
    func testAWholeVerb() throws {
        let rows = try XCTUnwrap(Conjugation(expression: "塗る", reading: "ぬる", classes: ["v5"])).rows
        XCTAssertEqual(rows.map { [$0.yes?.plain, $0.yes?.polite, $0.no?.plain, $0.no?.polite].map { $0?.text ?? "" }.joined(separator: " ") }, [
            "塗る 塗ります 塗らない 塗りません",
            "塗った 塗りました 塗らなかった 塗りませんでした",
            "塗って  塗らないで ",
            "塗っている 塗っています 塗っていない 塗っていません",
            "塗りたい 塗りたいです 塗りたくない 塗りたくないです",
            "塗れる 塗れます 塗れない 塗れません",
            "塗られる 塗られます 塗られない 塗られません",
            "塗らせる 塗らせます 塗らせない 塗らせません",
            "塗れば  塗らなければ ",
            "塗ったら 塗りましたら 塗らなかったら 塗りませんでしたら",
            "塗ろう 塗りましょう  ",
            "塗れ 塗りなさい 塗るな ",
            "塗ってください  塗らないでください ",
        ])
    }

    /// présent négatif, passé, pouvoir, passif, faire faire, 〜ば, faisons-le, ordre.
    func testEveryVerbClass() throws {
        for (expression, reading, rule, expected) in [
            ("買う", "かう", "v5", "買わない 買った 買える 買われる 買わせる 買えば 買おう 買え"),
            ("書く", "かく", "v5", "書かない 書いた 書ける 書かれる 書かせる 書けば 書こう 書け"),
            ("塞ぐ", "ふさぐ", "v5", "塞がない 塞いだ 塞げる 塞がれる 塞がせる 塞げば 塞ごう 塞げ"),
            ("外す", "はずす", "v5", "外さない 外した 外せる 外される 外させる 外せば 外そう 外せ"),
            ("打つ", "うつ", "v5", "打たない 打った 打てる 打たれる 打たせる 打てば 打とう 打て"),
            ("死ぬ", "しぬ", "v5", "死なない 死んだ 死ねる 死なれる 死なせる 死ねば 死のう 死ね"),
            ("運ぶ", "はこぶ", "v5", "運ばない 運んだ 運べる 運ばれる 運ばせる 運べば 運ぼう 運べ"),
            ("組む", "くむ", "v5", "組まない 組んだ 組める 組まれる 組ませる 組めば 組もう 組め"),
            ("張る", "はる", "v5", "張らない 張った 張れる 張られる 張らせる 張れば 張ろう 張れ"),
            ("張り付ける", "はりつける", "v1", "張り付けない 張り付けた 張り付けられる 張り付けられる 張り付けさせる 張り付ければ 張り付けよう 張り付けろ"),
            ("固定", "こてい", "vs", "固定しない 固定した 固定できる 固定される 固定させる 固定すれば 固定しよう 固定しろ"),
            ("する", "する", "vs", "しない した できる される させる すれば しよう しろ"),
            ("来る", "くる", "vk", "来ない 来た 来られる 来られる 来させる 来れば 来よう 来い"),
            ("行く", "いく", "v5", "行かない 行った 行ける 行かれる 行かせる 行けば 行こう 行け"),
            ("問う", "とう", "v5", "問わない 問うた 問える 問われる 問わせる 問えば 問おう 問え"),
            ("くれる", "くれる", "v1", "くれない くれた くれられる くれられる くれさせる くれれば くれよう くれ"),
        ] {
            let rows = try forms(expression, reading, rule)
            let found = [rows[.present]?.no, rows[.past]?.yes, rows[.potential]?.yes, rows[.passive]?.yes, rows[.causative]?.yes,
                         rows[.ba]?.yes, rows[.volitional]?.yes, rows[.imperative]?.yes].map { $0?.plain.text ?? "" }.joined(separator: " ")
            XCTAssertEqual(found, expected)
        }
    }

    func testIrregularReadingsAndPoliteForms() throws {
        let come = try forms("来る", "くる", "vk")
        XCTAssertEqual(come[.present]?.no?.plain.reading, "こない")
        XCTAssertEqual(come[.present]?.yes?.polite?.reading, "きます")
        XCTAssertEqual(come[.ba]?.yes?.plain.reading, "くれば")
        XCTAssertEqual(try forms("持って来る", "もってくる", "vk")[.present]?.no?.plain, Conjugation.Form("持って来ない", "もってこない"))
        XCTAssertEqual(try forms("行く", "ゆく", "v5")[.te]?.yes?.plain, Conjugation.Form("行って", "いって"))
        XCTAssertEqual(try forms("下さる", "くださる", "v5")[.present]?.yes?.polite?.text, "下さいます")
        let be = try forms("有る", "ある", "v5")
        XCTAssertEqual(be[.present]?.no?.plain.text, "ない")
        XCTAssertNil(be[.imperative])
        XCTAssertNil(try forms("分かる", "わかる", "v5")[.potential])
    }

    /// Erreurs trouvées le 26/12/2026 en comparant chaque forme avec la table de conjugaison de JMdictDB (Stuart McGraw, GPL :
    /// consultée sur le Mac, jamais copiée ici).
    func testFormsCheckedAgainstJMdictDB() throws {
        XCTAssertEqual(try forms("暮れる", "くれる", "v1")[.imperative]?.yes?.plain.text, "暮れろ")
        XCTAssertEqual(try forms("ふくれる", "ふくれる", "v1")[.imperative]?.yes?.plain.text, "ふくれろ")
        XCTAssertEqual(try forms("出してくれる", "だしてくれる", "v1")[.imperative]?.yes?.plain.text, "出してくれ")
        let may = try forms("可能性がある", "かのうせいがある", "v5")
        XCTAssertEqual([may[.present]?.no, may[.past]?.no, may[.te]?.no, may[.ba]?.no].map { $0?.plain.text }, ["可能性がない", "可能性がなかった", "可能性がなくて", "可能性がなければ"])
        XCTAssertEqual(try forms("らっしゃる", "らっしゃる", "v5", "v5aru")[.present]?.yes?.polite?.text, "らっしゃいます")
        XCTAssertNil(Conjugation(expression: "相半ばする", reading: "あいなかばする", classes: ["vs", "vs-s"]))
    }

    func testAdjectives() throws {
        let high = try forms("高い", "たかい", "adj-i")
        XCTAssertEqual([high[.present]?.no, high[.past]?.yes, high[.past]?.no, high[.te]?.yes, high[.ba]?.yes, high[.adverb]?.yes].map { $0?.plain.text },
                       ["高くない", "高かった", "高くなかった", "高くて", "高ければ", "高く"])
        XCTAssertEqual(try forms("いい", "いい", "adj-i")[.past]?.yes?.plain.text, "よかった")
        XCTAssertEqual(try forms("良い", "いい", "adj-i")[.past]?.yes?.plain, Conjugation.Form("良かった", "よかった"))
        XCTAssertEqual(try forms("格好いい", "かっこういい", "adj-i")[.present]?.no?.plain.text, "格好よくない")
        XCTAssertEqual(try forms("可愛い", "かわいい", "adj-i")[.present]?.no?.plain, Conjugation.Form("可愛くない", "かわいくない"))
        XCTAssertEqual(try forms("かわいい", "かわいい", "adj-i")[.present]?.no?.plain.text, "かわいくない")
    }

    /// Un nom, une classe inconnue ou un verbe à deux conjugaisons : pas d'onglet plutôt qu'une forme fausse.
    func testNothingRatherThanAWrongForm() {
        for (expression, reading, rules) in [("天井", "てんじょう", []), ("天井", "てんじょう", ["n"]), ("愛する", "あいする", ["vs"]),
                                             ("感ずる", "かんずる", ["vz"]), ("為る", "する", ["vs"]),
                                             ("論ずる", "ろんずる", ["vs"]), ("起こり得る", "おこりうる", ["v1"]), ("きる", "きる", ["v1", "v5r"]), ("気がする", "きがする", ["vs"]), ("ござる", "ござる", ["v5"]),
                                             ("物に帰する", "ものにきする", ["vs"]), ("静か", "しずか", ["adj-na"]), ("高", "たか", ["v5"])] {
            XCTAssertNil(Conjugation(expression: expression, reading: reading, classes: rules), expression)
        }
    }

    /// Chaque forme montrée se retrouve dans le dictionnaire quand on la touche dans un livre.
    func testEveryFormLeadsBackToTheWord() throws {
        let transformer = LanguageTransformer.japanese
        for (expression, reading, rule) in [("塗る", "ぬる", "v5"), ("書く", "かく", "v5"), ("塞ぐ", "ふさぐ", "v5"), ("外す", "はずす", "v5"), ("組む", "くむ", "v5"),
                                            ("食べる", "たべる", "v1"), ("来る", "くる", "vk"), ("する", "する", "vs"), ("高い", "たかい", "adj-i")] {
            let flags = transformer.conditionFlags(partsOfSpeech: [rule])
            for row in try XCTUnwrap(Conjugation(expression: expression, reading: reading, classes: [rule])).rows {
                // 〜てください : deux mots, la recherche s'arrête au premier.
                for cell in [row.yes, row.no].compactMap({ $0 }) where row.kind != .request {
                    // Les règles de Yomitan ignorent 〜ないで et 〜るな : la recherche raccourcit le texte et trouve 〜ない ou le mot.
                    let short = cell == row.no && [.te, .imperative].contains(row.kind) && rule != "adj-i"
                    XCTAssertTrue(transformer.transform(short ? String(cell.plain.text.dropLast()) : cell.plain.text).contains { $0.text == expression && LanguageTransformer.conditionsMatch($0.conditions, flags) },
                                  cell.plain.text)
                }
            }
        }
    }

    /// 固定, 施工 et いい n'ont aucune `rules` : leur classe est dans l'étiquette (JMdict) ou dans la définition (Jitendex).
    func testTheClassMayBeOutsideTheRules() throws {
        func term(_ expression: String, _ reading: String, rules: [String] = [], tags: [String] = [], glossary: String = "[]") -> TermResult {
            TermResult(expression: expression, reading: reading, matchedText: expression, inflectionRules: [], definitions: [
                .init(dictionaryId: 1, dictionaryTitle: "D", tags: tags.map { TagRow(name: $0, category: "", order: 0, notes: "", score: 0) }, termTags: [],
                      rules: rules, glossaryJSON: glossary, score: 0, sequence: 0)], frequencies: [], pitches: [], ipa: [])
        }
        func code(_ name: String) -> String { #"[{"data":{"class":"tag","content":"part-of-speech-info","code":"\#(name)"}}]"# }
        XCTAssertEqual(Conjugation(term("固定", "こてい", tags: ["n", "vs", "vt"]))?.rows.first?.yes?.plain.text, "固定する")
        XCTAssertEqual(Conjugation(term("施工", "せこう", glossary: code("vs")))?.rows.first?.no?.plain.text, "施工しない")
        XCTAssertEqual(Conjugation(term("いい", "いい", glossary: code("adj-ix")))?.rows.first?.no?.plain.text, "よくない")
        XCTAssertEqual(Conjugation(term("とう", "とう", rules: ["v5"], glossary: code("v5u-s")))?.rows[1].yes?.plain.text, "とうた")
        // 愛す porte « vs v5 » : seule la seconde classe est la sienne.
        XCTAssertEqual(Conjugation(term("愛す", "あいす", rules: ["vs", "v5"]))?.rows.first?.no?.plain.text, "愛さない")
        XCTAssertNil(Conjugation(term("天井", "てんじょう", tags: ["n"], glossary: code("n"))))
    }

    /// Relecture de la 142 : うまくいく donnait うまくいいた.
    func testVerbsEndingInIku() throws {
        func te(_ expression: String, _ reading: String, _ classes: [String] = ["v5"]) -> [String]? {
            Conjugation(expression: expression, reading: reading, classes: classes).map { [$0.rows[1].yes!.plain.text, $0.rows[2].yes!.plain.text, $0.rows[2].yes!.plain.reading] }
        }
        XCTAssertEqual(te("うまくいく", "うまくいく"), ["うまくいった", "うまくいって", "うまくいって"])
        XCTAssertEqual(te("納得がいく", "なっとくがいく"), ["納得がいった", "納得がいって", "なっとくがいって"])
        XCTAssertEqual(te("往く", "いく"), ["往った", "往って", "いって"])
        XCTAssertEqual(te("連れてゆく", "つれてゆく"), ["連れていった", "連れていって", "つれていって"])
        XCTAssertEqual(te("ゆく", "ゆく"), ["いった", "いって", "いって"])
        XCTAssertEqual(te("行く", "ゆく"), ["行った", "行って", "いって"])
        XCTAssertEqual(te("てく", "てく", ["v5", "v5k-s"]), ["てった", "てって", "てって"], "持ってく")
        XCTAssertEqual(te("書く", "かく"), ["書いた", "書いて", "かいて"])
        for (expression, reading) in [("消えゆく", "きえゆく"), ("去り行く", "さりゆく"), ("死にゆく", "しにゆく"), ("心ゆく", "こころゆく")] {
            XCTAssertNil(te(expression, reading), expression)
        }
    }

    func testTheFormReadInTheBookIsHighlighted() throws {
        func page(_ matched: String, _ expression: String = "塗る", _ reading: String = "ぬる", _ rule: String = "v5") throws -> String {
            let term = TermResult(expression: expression, reading: reading, matchedText: matched, inflectionRules: [], definitions: [], frequencies: [], pitches: [], ipa: [])
            return GlossaryRenderer().page(forms: try XCTUnwrap(Conjugation(expression: expression, reading: reading, classes: [rule])), of: term)
        }
        XCTAssertTrue(try page("塗らない").contains("</em><ruby>塗<rt>ぬ</rt></ruby>らない<small>"), "la case lue, pas sa ligne")
        // « Pouvoir manger » ou « être mangé » : la fiche ne tranche pas.
        XCTAssertEqual(try page("食べられる", "食べる", "たべる", "v1").components(separatedBy: "class=\"read\"").count, 3)
        XCTAssertEqual(try page("塗らない").components(separatedBy: "class=\"read\"").count, 2)
        XCTAssertTrue(try page("塗らない").contains("<ruby>塗<rt>ぬ</rt></ruby>らない"))
        XCTAssertFalse(try page("塗る").contains("class=\"read\""))
        XCTAssertFalse(try page("塗らなければならない").contains("class=\"read\""))
    }
}

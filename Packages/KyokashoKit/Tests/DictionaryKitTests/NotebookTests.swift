// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GRDB
import XCTest
@testable import DictionaryKit

/// Dictionnaire en cahier : rangement, choix des mots et contenu d'une page (entrées écrites pour le test).
final class NotebookTests: XCTestCase {
    private var db: DictionaryDatabase!

    override func setUpWithError() throws { db = try DictionaryDatabase.inMemory() }

    /// (forme, lecture, étiquettes, classe, définition, étiquettes du mot)
    private func dictionary(_ title: String, priority: Int = 0, _ terms: [(String, String, String, String, String, String)]) throws -> Int64 {
        try db.writer.write { d in
            var info = DictionaryInfo(title: title, revision: "1", format: 3, priority: priority, enabled: true, termCount: terms.count)
            try info.insert(d)
            let id = info.id ?? d.lastInsertedRowID
            for term in terms {
                try d.execute(sql: """
                    INSERT INTO term (dictionaryId, expression, reading, definitionTags, rules, score, glossary, sequence, termTags)
                    VALUES (?, ?, ?, ?, ?, 0, ?, 0, ?)
                    """, arguments: [id, term.0, term.1, term.2, term.3, term.4, term.5])
            }
            return id
        }
    }

    private func readings(_ list: [String]) -> [String] {
        list.sorted { KanaOrder($0)! < KanaOrder($1)! }
    }

    /// Ordre d'un dictionnaire papier, relevé à la main : les sons voisins se mêlent.
    func testOrderOfAPaperDictionary() {
        let expected = ["あい", "アイス", "かき", "かぎ", "がき", "かく", "きやく", "きゃく", "こい", "コーヒー", "こおり", "てんき", "でんき", "テント", "てんどん", "は", "ば", "ぱ", "パン", "わ", "を", "ん"]
        XCTAssertEqual(readings(expected.shuffled()), expected)
        XCTAssertEqual(readings(["はっぱ", "はつは", "はつ"]), ["はつ", "はつは", "はっぱ"])
        XCTAssertEqual(KanaOrder("てんじょう")?.first, "て")
        XCTAssertEqual(KanaOrder("ガラス")?.first, "か")
    }

    func testOnlyKanaReadingsHaveAPlace() {
        for text in ["", "稱す", "maison", "CD", "々"] { XCTAssertNil(KanaOrder(text), text) }
        XCTAssertEqual(KanaOrder("アイ・エス")?.head, KanaOrder("あいえす")?.head, "le point ne compte pas")
        XCTAssertNotNil(KanaOrder(String(repeating: "あ", count: 60)), "lecture très longue")
    }

    func testAWordOfTwoDictionariesIsOneLineAndCommonHomophonesComeFirst() throws {
        let english = try dictionary("Jitendex.org [1]", priority: 2, [
            ("転機", "てんき", "", "", #"["turning point"]"#, ""), ("天気", "てんき", "★", "", #"["weather"]"#, ""),
            ("電氣", "でんき", "old\u{A0}kanji\u{A0}form", "", #"["electricity"]"#, ""), ("稱す", "稱す", "", "v5", #"["to name"]"#, "")])
        let french = try dictionary("JMdict (French) [1]", priority: 0, [("天気", "てんき", "n", "", #"["temps","beau temps"]"#, "⭐ ichi")])
        let names = try dictionary("JMnedict [1]", priority: 3, [("天木", "てんき", "surname", "", #"["Tenki"]"#, "")])
        let index = try db.notebookIndex(dictionaryIds: [english, french, names])
        XCTAssertEqual(index.count, 2, "ni nom propre, ni graphie ancienne, ni forme sans lecture")
        XCTAssertEqual(index.common, [0])
        let words = try db.notebookWords([0, 1], in: index, languages: [.french, .english])
        XCTAssertEqual(words.map(\.expression), ["天気", "転機"])
        XCTAssertEqual(words.map(\.senses), [["temps; beau temps"], ["turning point"]], "l'anglais seulement sans français")
        XCTAssertEqual(words[0].kind, .noun)
        XCTAssertEqual(try db.notebookWords([0], in: index, languages: [.english, .french])[0].senses, ["weather"])
        XCTAssertEqual(index.words([("天気", "てんき"), ("absent", "ない")]), [0])
        XCTAssertEqual(try db.notebookIndex(dictionaryIds: [names]).count, 0)
        let wiktionary = try dictionary("wty-fr-fr", [("ア", "ア", "", "", #"["mot"]"#, "")])
        XCTAssertEqual(try db.notebookIndex(dictionaryIds: [wiktionary]).count, 0, "le dictionnaire français n'est pas parcouru")
        // Un nom propre étoilé reste dans « Mes mots » (relecture de la 142), sans doubler un mot ordinaire étoilé.
        let starred = try db.notebookIndex(dictionaryIds: [english, french, names], starred: [("天木", "てんき"), ("天気", "てんき")])
        XCTAssertEqual(starred.count, 3)
        XCTAssertEqual(starred.words([("天木", "てんき")]).count, 1)
        XCTAssertEqual(starred.rows(of: 0).count, 2)
        XCTAssertEqual(try db.notebookIndex(dictionaryIds: []).count, 0)
    }

    /// Vu à l'iPad simulé : アームウォーマ, « → アームウォーマー redirected from… ».
    func testARedirectionIsNotAWordOfTheNotebook() throws {
        let id = try dictionary("Jitendex.org [1]", [("アーミー", "アーミー", "", "", #"["army"]"#, ""), ("アーミィ", "アーミィ", "", "", #"["→ アーミー"]"#, "")])
        try db.writer.write { try $0.execute(sql: "UPDATE term SET sequence = -1013760 WHERE expression = 'アーミィ'") }
        let index = try db.notebookIndex(dictionaryIds: [id])
        XCTAssertEqual(try db.notebookWords(Array(0..<index.count), in: index, languages: [.english]).map(\.expression), ["アーミー"])
    }

    func testPositionOpensLikeAPaperDictionary() throws {
        let id = try dictionary("D", ["あき", "いえ", "かべ", "ぬる", "はこ", "わく"].map { ($0, $0, $0 == "ぬる" || $0 == "わく" ? "★" : "", "", #"["x"]"#, "") })
        let index = try db.notebookIndex(dictionaryIds: [id])
        XCTAssertEqual(["あ", "う", "か", "な", "ん"].map { index.position(of: $0, in: nil) }, [0, 2, 2, 3, 6])
        XCTAssertEqual(index.common, [3, 5])
        XCTAssertEqual(["あ", "ぬる", "は", "ん"].map { index.position(of: $0, in: index.common) }, [0, 0, 1, 2], "place dans la liste choisie")
        XCTAssertEqual(index.position(of: "abc", in: nil), 0)
        XCTAssertEqual(index.letter(of: 2), "か")
        XCTAssertEqual((0..<6).map { index.tab(of: $0) }, [0, 0, 1, 4, 5, 9])
        XCTAssertEqual(["ゆき", "ろう", "ん"].map { KanaOrder($0)?.tab }, [7, 8, 9])
    }

    /// 上手 : じょうず dans le livre, ou la lecture fréquente quand le livre ne dit rien ; jamais les deux.
    func testAWordOfTheBookHasOneReading() throws {
        let id = try dictionary("D", [("上手", "うわて", "", "", #"["x"]"#, ""), ("上手", "かみて", "", "", #"["x"]"#, ""), ("上手", "じょうず", "★", "", #"["x"]"#, ""), ("板", "いた", "", "", #"["x"]"#, "")])
        let index = try db.notebookIndex(dictionaryIds: [id])
        XCTAssertEqual(index.words(writtenAs: [("上手", "")]), [3])
        XCTAssertEqual(index.words(writtenAs: [("上手", "かみて"), ("板", ""), ("absent", "")]), [0, 2])
        XCTAssertEqual(index.words(writtenAs: [("上手", "じょうず"), ("上手", "うわて")]).count, 2, "deux lectures vues dans les livres")
        XCTAssertEqual(index.words(writtenAs: [("板", "ばん")]), [0], "lecture inconnue du dictionnaire")
    }

    func testAVerbShowsItsKindAndForms() throws {
        let code = { (name: String) in #"[{"type":"structured-content","content":[{"data":{"class":"tag","content":"part-of-speech-info","code":"\#(name)"},"content":"x","tag":"span"},{"tag":"ul","data":{"content":"glossary"},"content":[{"tag":"li","content":"one"},{"tag":"li","content":"two"}]},{"tag":"ul","data":{"content":"glossary"},"content":{"tag":"li","content":"three"}}]}]"# }
        let id = try dictionary("Jitendex.org [1]", [
            ("固定", "こてい", "", "", code("vs"), ""), ("塗る", "ぬる", "★", "v5", #"["to paint"]"#, ""), ("天井", "てんじょう", "", "", code("n"), ""),
            ("静か", "しずか", "", "", code("adj-na"), ""), ("高い", "たかい", "", "adj-i", #"["high"]"#, "")])
        let index = try db.notebookIndex(dictionaryIds: [id])
        let words = try db.notebookWords(Array(0..<5), in: index, languages: [.french, .english])
        XCTAssertEqual(words.map(\.expression), ["固定", "静か", "高い", "天井", "塗る"])
        XCTAssertEqual(words.map(\.kind), [.suruNoun, .naAdjective, .iAdjective, .noun, .verb])
        XCTAssertEqual(words.map(\.forms), [["固定して", "固定しない"], [], ["高くて", "高くない"], [], ["塗って", "塗らない"]])
        XCTAssertEqual(words[0].senses, ["one; two", "three"], "un numéro par sens")
    }

    /// Un dictionnaire japonais : sa définition, ni ses liens ni son exemple.
    func testAJapaneseSenseStaysAlone() throws {
        let gloss = #"[{"type":"structured-content","content":[{"tag":"ol","data":{"content":"glosses"},"content":[{"tag":"li","content":[{"tag":"div","content":["親しい交わり。",{"tag":"details","data":{"content":"details-entry-examples"},"content":"1 例"}]}]}]},{"tag":"div","data":{"content":"backlink"},"content":"Wiktionary | Kaikki"}]}]"#
        let id = try dictionary("wty-ja-ja", [("親交", "しんこう", "", "", gloss, ""), ("しんこう", "しんこう", "", "", #"[["親交",["transliteration"]]]"#, "")])
        let index = try db.notebookIndex(dictionaryIds: [id])
        let words = try db.notebookWords(Array(0..<2), in: index, languages: [.french])
        XCTAssertEqual(Set(words.flatMap(\.senses)), ["親しい交わり。", "→ 親交"])
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Ligne « FR » (AV-UX-C-17) : un sens, une ligne ; rien si le français existe ; rien d'appliqué sans un toucher.
final class KeptWordTests: XCTestCase {
    /// Même forme que Jitendex : un nœud `glossary` par sens, puis des exemples et des renvois qui n'en sont pas.
    private let jitendex = #"""
        [{"type":"structured-content","content":[{"tag":"ol","content":[
        {"tag":"li","data":{"content":"sense"},"content":[{"tag":"ul","data":{"content":"glossary"},"content":[{"tag":"li","content":"trouble"},{"tag":"li","content":"bother"}]},
        {"tag":"div","data":{"content":"xref-glossary"},"content":"something else"}]},
        {"tag":"li","data":{"content":"sense"},"content":{"tag":"ul","data":{"content":"glossary"},"content":{"tag":"li","content":"care"}}}]}]}]
        """#

    private func term(_ definitions: [(title: String, glossary: String)], expression: String = "面倒", reading: String = "めんどう") -> TermResult {
        TermResult(expression: expression, reading: reading, matchedText: expression, inflectionRules: [], definitions: definitions.map {
            .init(dictionaryId: 1, dictionaryTitle: $0.title, tags: [], termTags: [], rules: [], glossaryJSON: $0.glossary, score: 0, sequence: 0)
        }, frequencies: [], pitches: [], ipa: [])
    }

    func testOneLinePerEnglishSense() {
        let places = EnglishSenses.places(in: [term([("Jitendex.org [2026-10-03]", jitendex)])])
        XCTAssertEqual(places.map(\.id), ["0-0-0", "0-0-1"])
        XCTAssertEqual(places.map(\.sense.text), ["trouble; bother", "care"])
        XCTAssertEqual(places.first?.sense.dictionary, "Jitendex.org", "une mise à jour du dictionnaire garde le choix")
        XCTAssertEqual(EnglishSenses.places(in: [term([("Autre", #"["lintel","head jamb"]"#)])]).map(\.sense.text), ["lintel; head jamb"])
    }

    /// Dictionnaire simple : toute la définition identifie le sens, l'IA ne reçoit que les premières gloses courtes.
    func testWholeDefinitionIdentifiesThePlainSense() {
        let long = String(repeating: "explanation ", count: 20)
        func place(_ last: String) -> EnglishSenses.Place? {
            EnglishSenses.places(in: [term([("Autre", "[\"a one\",\"b two\",\"c three\",\"d four\",\"\(long)\",\"\(last)\"]")])]).first
        }
        XCTAssertEqual(place("five")?.question, "a one; b two; c three; d four")
        XCTAssertNotEqual(place("five")?.sense, place("six")?.sense)
    }

    func testNameOnlyWordHasNothingToTranslate() {
        XCTAssertTrue(EnglishSenses.isOnlyName(term([("JMnedict [2026-11-03]", #"["Tanaka"]"#)])))
        XCTAssertFalse(EnglishSenses.isOnlyName(term([("JMnedict [x]", #"["Tanaka"]"#), ("Autre", #"["paddy"]"#)])))
        XCTAssertFalse(EnglishSenses.isOnlyName(term([])))
    }

    /// Glose de deux lettres : gardée pour un dictionnaire connu comme anglais, jamais devinée ailleurs.
    func testShortGlossOfAnEnglishDictionary() {
        XCTAssertEqual(EnglishSenses.places(in: [term([("Jitendex.org [x]", #"["up"]"#)])]).map(\.question), ["up"])
        XCTAssertEqual(EnglishSenses.places(in: [term([("Autre", #"["up"]"#)])]), [])
        XCTAssertEqual(EnglishSenses.places(in: [term([("Jitendex.org [x]", #"["上"]"#)])]), [])
    }

    func testNoLineWhenFrenchExistsNorForNamesOrJapanese() {
        for title in ["JMdict (French) [2026-11-03]", "Lexique du design d'intérieur (Wikipédia, Wiktionnaire)", "wty-ja-fr", "Dictionnaire français"] {
            XCTAssertEqual(EnglishSenses.places(in: [term([("Jitendex.org [x]", jitendex), (title, #"["ennui"]"#)])]), [], title)
        }
        XCTAssertFalse(EnglishSenses.isFrench(title: "Jitendex.org [2026-10-03]"))
        XCTAssertEqual(EnglishSenses.places(in: [term([("JMnedict [x]", #"["Mendou (surname)"]"#)])]), [])
        XCTAssertEqual(EnglishSenses.places(in: [term([("大辞林", #"["手間がかかること"]"#)])]), [])
        XCTAssertEqual(EnglishSenses.places(in: []), [])
    }

    /// 人気 (にんき, ひとけ) : deux lectures, deux sens distincts ; un autre mot plus court n'a pas de ligne.
    func testHomographsAreKeptApart() {
        let terms = [term([("A", #"["popularity"]"#)], expression: "人気", reading: "にんき"),
                     term([("A", #"["sign of life"]"#)], expression: "人気", reading: "ひとけ"),
                     term([("A", #"["person"]"#)], expression: "人", reading: "ひと")]
        let places = EnglishSenses.places(in: terms)
        XCTAssertEqual(places.map(\.id), ["0-0-0", "1-0-0"])
        XCTAssertNotEqual(places[0].sense, places[1].sense)
    }

    func testChoicesPutEnglishFirstAndMergeEqualAnswers() {
        XCTAssertEqual(KeptWord.choices(english: "linteau", japanese: "duck").map(\.text), ["linteau", "duck"])
        XCTAssertEqual(KeptWord.choices(english: "plafond", japanese: "plafond"), [.init(text: "plafond", english: true, japanese: true)])
        XCTAssertEqual(KeptWord.choices(english: nil, japanese: "plafond").map(FrenchRow.source), ["日"])
        XCTAssertEqual(KeptWord.choices(english: nil, japanese: nil), [])
    }

    /// Sens réécrit par une mise à jour du dictionnaire : le mot gardé revient en proposition, pas pour un sens affiché.
    func testKeptWordOfAVanishedSenseIsOfferedAgain() {
        let old = KeptWord.Sense(expression: "鴨居", reading: "かもい", dictionary: "Jitendex.org", text: "lintel")
        let new = KeptWord.Sense(expression: "鴨居", reading: "かもい", dictionary: "Jitendex.org", text: "lintel (grooved)")
        let words = [KeptWord(sense: old, text: "linteau", choices: []),
                     KeptWord(sense: .init(expression: "敷居", reading: "しきい", text: "sill"), text: "seuil", choices: [])]
        XCTAssertEqual(KeptWord.orphans(of: new, shown: [new], in: words), ["linteau"])
        XCTAssertEqual(KeptWord.orphans(of: new, shown: [new, old], in: words), [])
    }

    func testRowEscapesTextAndMarksTheKeptWord() {
        let row = FrenchRow.choices([.init(text: "<b>\"x\"</b>", english: true, japanese: false)], selected: "à moi", note: "<i>")
        XCTAssertFalse(row.html.contains("<b>\"x"))
        XCTAssertFalse(row.html.contains("<em><i>"))
        XCTAssertTrue(row.html.contains("class=\"on\" data-v=\"à moi\""), "un mot écrit à la main reste visible parmi les choix")
        XCTAssertTrue(FrenchRow.kept("linteau", lookup: true).html.contains("data-w=\"book\""))
        XCTAssertFalse(FrenchRow.kept("date de livraison", lookup: FrenchRow.isSingleWord("date de livraison")).html.contains("data-w=\"book\""))
    }

    func testKeptWordsComeFirstOnTheCard() {
        let word = term([("Jitendex.org [x]", #"["trouble"]"#)])
        let fields = CardFields.make(term: EnglishSenses.term(word, withFrench: ["ennui"]))
        XCTAssertEqual(fields["Sens"], "<ol><li>ennui</li><li>trouble</li></ol>")
        XCTAssertEqual(EnglishSenses.term(word, withFrench: []), word)
    }

    func testPageMarksEachDefinition() {
        let html = GlossaryRenderer().page(terms: [term([("A", #"["one"]"#), ("A", #"["two"]"#)])], dictionaries: [])
        XCTAssertTrue(html.contains("data-def=\"0-0\"") && html.contains("data-def=\"0-1\""))
    }
}

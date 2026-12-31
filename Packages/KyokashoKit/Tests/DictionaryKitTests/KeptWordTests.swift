// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Traduction mot à mot (AV-UX-C-17) : un sens, une ligne ; rien d'appliqué sans un toucher.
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

    /// Même mot que l'IA : tapé, il est à lui ; choisi dans la liste, il vient d'elle. Vrai aussi une fois relu du disque.
    func testAWordTypedByHandIsNotTheAIs() throws {
        let sense = KeptWord.Sense(expression: "天井"), choices = KeptWord.choices(english: "plafond", japanese: "voûte")
        let typed = KeptWord.written("plafond", for: sense, choices: choices)
        XCTAssertFalse(try JSONDecoder().decode(KeptWord.self, from: JSONEncoder().encode(typed)).isFromAI)
        XCTAssertEqual(typed.choices.map(\.text), ["voûte"])
        XCTAssertTrue(KeptWord(sense: sense, text: "plafond", choices: choices).isFromAI)
    }

    func testOneLinePerEnglishSense() {
        let places = EnglishSenses.places(in: [term([("Jitendex.org [2026-10-03]", jitendex)])])
        XCTAssertEqual(places.count, 2)
        XCTAssertEqual(places.map(\.sense.text), ["trouble; bother", "care"])
        XCTAssertEqual(places.first?.sense.dictionary, "Jitendex.org", "une mise à jour du dictionnaire garde le choix")
        XCTAssertEqual(EnglishSenses.places(in: [term([("Autre", #"["lintel","head jamb"]"#)])]).map(\.sense.text), ["lintel; head jamb"])
    }

    /// Recette 1.8.6 (140) : JMdict et Jitendex proposaient deux fois le même sens à traduire.
    func testSameSenseFromTwoDictionariesIsOneLine() {
        let places = EnglishSenses.places(in: [term([("Jitendex.org [2026-10-03]", jitendex), ("JMdict [2026-10-20]", #"["Bother","trouble"]"#),
                                                     ("Autre", #"["nuisance"]"#)])])
        XCTAssertEqual(places.count, 4)
        let lines = EnglishSenses.distinct(places) { _ in false }
        XCTAssertEqual(lines.map(\.question), ["trouble; bother", "care", "nuisance"])
        // Le mot gardé sur le second dictionnaire reste visible, à la place du premier.
        XCTAssertEqual(EnglishSenses.distinct(places) { $0.dictionary == "JMdict" }.map(\.sense.dictionary), ["JMdict", "Jitendex.org", "Autre"])
        XCTAssertEqual(EnglishSenses.distinct(places) { ["JMdict", "Jitendex.org"].contains($0.dictionary) }.count, 4, "deux mots gardés : deux lignes")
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

    /// Glose de deux lettres : gardée pour un dictionnaire connu comme anglais, jamais devinée ailleurs.
    func testShortGlossOfAnEnglishDictionary() {
        XCTAssertEqual(EnglishSenses.places(in: [term([("Jitendex.org [x]", #"["up"]"#)])]).map(\.question), ["up"])
        XCTAssertEqual(EnglishSenses.places(in: [term([("Autre", #"["up"]"#)])]), [])
        XCTAssertEqual(EnglishSenses.places(in: [term([("Jitendex.org [x]", #"["上"]"#)])]), [])
    }

    /// Un dictionnaire français répond : les sens anglais restent à traduire, le français n'est pas pris pour de l'anglais.
    func testFrenchDictionaryKeepsTheEnglishSenses() {
        for title in ["JMdict (French) [2026-11-03]", "Lexique du design d'intérieur (Wikipédia, Wiktionnaire)", "wty-ja-fr", "Dictionnaire français"] {
            let terms = [term([(title, #"["ennui profond"]"#), ("Jitendex.org [x]", jitendex)])]
            XCTAssertEqual(EnglishSenses.places(in: terms).map(\.sense.text), ["trouble; bother", "care"], title)
            XCTAssertEqual(EnglishSenses.french(in: terms), "ennui profond", title)
        }
        XCTAssertNil(EnglishSenses.french(in: [term([("Jitendex.org [x]", jitendex)])]))
    }

    /// 人気 se lit にんき ou ひとけ : le français de l'un n'est pas celui de l'autre.
    func testFrenchReminderKeepsToTheReading() {
        func ninki(_ reading: String, _ title: String, _ gloss: String) -> TermResult {
            term([(title, "[\"\(gloss)\"]")], expression: "人気", reading: reading)
        }
        let terms = [ninki("ひとけ", "Jitendex.org [x]", "sign of life"), ninki("にんき", "JMdict (French)", "popularité")]
        XCTAssertNil(EnglishSenses.french(in: terms))
        XCTAssertEqual(EnglishSenses.french(in: terms.reversed()), "popularité")
    }

    func testNoSenseForNamesNorJapanese() {
        XCTAssertFalse(EnglishSenses.isFrench(title: "Jitendex.org [2026-10-03]"))
        XCTAssertEqual(EnglishSenses.places(in: [term([("JMnedict [x]", #"["Mendou (surname)"]"#)])]), [])
        XCTAssertEqual(EnglishSenses.places(in: [term([("大辞林", #"["手間がかかること"]"#)])]), [])
        XCTAssertEqual(EnglishSenses.places(in: []), [])
    }

    /// Un kanji a sa question anglaise, et son mot gardé garde la même clé qu'avant.
    func testKanjiIsAskedFromItsEnglishMeanings() {
        func kanji(_ entries: [(title: String, meanings: [String])]) -> KanjiResult {
            KanjiResult(character: "天", entries: entries.map {
                .init(dictionaryTitle: $0.title, onyomi: [], kunyomi: [], meanings: $0.meanings, stats: [:], tags: [])
            }, frequencies: [])
        }
        let both = kanji([("KANJIDIC (French)", ["cieux", "ciel"]), ("KANJIDIC (English)", ["heavens", "sky"])])
        let places = EnglishSenses.places(in: both)
        XCTAssertEqual(places.map(\.question), ["heavens, sky"])
        XCTAssertEqual(places.first?.sense, KeptWord.Sense(expression: "天"))
        XCTAssertEqual(EnglishSenses.french(in: both), "cieux, ciel")
        XCTAssertTrue(GlossaryRenderer().page(kanji: both).contains(GlossaryRenderer.frenchPlace), "place du mot gardé")
        XCTAssertEqual(EnglishSenses.places(in: kanji([("KANJIDIC (French)", ["cieux"])])), [])
    }

    /// 人気 (にんき, ひとけ) : deux lectures, deux sens distincts ; un autre mot plus court n'a pas de ligne.
    func testHomographsAreKeptApart() {
        let terms = [term([("A", #"["popularity"]"#)], expression: "人気", reading: "にんき"),
                     term([("A", #"["sign of life"]"#)], expression: "人気", reading: "ひとけ"),
                     term([("A", #"["person"]"#)], expression: "人", reading: "ひと")]
        let places = EnglishSenses.places(in: terms)
        XCTAssertEqual(places.count, 2)
        XCTAssertNotEqual(places[0].sense, places[1].sense)
    }

    func testChoicesPutEnglishFirstAndMergeEqualAnswers() {
        XCTAssertEqual(KeptWord.choices(english: "linteau", japanese: "duck").map(\.text), ["linteau", "duck"])
        XCTAssertEqual(KeptWord.choices(english: "plafond", japanese: "plafond"), [.init(text: "plafond", english: true, japanese: true)])
        XCTAssertEqual(KeptWord.choices(english: "Plafond", japanese: "plafond").map(\.text), ["Plafond"], "une majuscule n'en fait pas une autre proposition")
        XCTAssertEqual(KeptWord.choices(english: nil, japanese: "plafond").map(FrenchRow.source), ["d’après le japonais"])
        XCTAssertEqual(KeptWord.choices(english: nil, japanese: nil), [])
    }

    /// Sens réécrit par une mise à jour du dictionnaire : le mot gardé revient en proposition, pas pour un sens affiché.
    func testKeptWordOfAVanishedSenseIsOfferedAgain() {
        let old = KeptWord.Sense(expression: "鴨居", reading: "かもい", dictionary: "Jitendex.org", text: "lintel")
        let new = KeptWord.Sense(expression: "鴨居", reading: "かもい", dictionary: "Jitendex.org", text: "lintel (grooved)")
        let words = [KeptWord(sense: old, text: "linteau", choices: []),
                     KeptWord(sense: .init(expression: "敷居", reading: "しきい", text: "sill"), text: "seuil", choices: [])]
        XCTAssertEqual(KeptWord.orphans(of: new, shown: [new], in: words).map(\.text), ["linteau"])
        XCTAssertEqual(KeptWord.orphans(of: new, shown: [new, old], in: words), [])
        // Reproposé avec son origine ; tapé à la main pour un sens et choisi pour un autre, il est à lui.
        let choices = KeptWord.choices(english: "linteau", japanese: nil)
        let chosen = KeptWord(sense: old, text: "linteau", choices: choices)
        var other = old
        other.text += " (autre)"
        XCTAssertEqual(KeptWord.orphans(of: new, shown: [new], in: [chosen]).map(\.isFromAI), [true])
        XCTAssertEqual(KeptWord.orphans(of: new, shown: [new], in: [chosen, .written("linteau", for: other, choices: choices)]).map(\.isFromAI), [false])
    }

    func testKeptWordIsEscapedInThePage() {
        let box = FrenchRow.box(mine: [], words: ["<b>\"x\"</b>"], texts: ["<i>y</i>\nz"]) ?? ""
        XCTAssertTrue(box.contains("&lt;b&gt;") && box.contains("<li>&lt;i&gt;y&lt;/i&gt;</li><li>z</li>") && box.contains("Traduction de l'IA de l'iPad"))
        XCTAssertFalse(box.contains("<b>\"x") || box.contains("<i>"))
        // Son mot et la réponse de l'IA : chacun son cadre, chacun son bouton.
        let both = (FrenchRow.box(mine: ["<x>"], words: [], texts: ["y"]) ?? "").components(separatedBy: "<div class=\"ai\">")
        XCTAssertEqual(both.count, 2)
        XCTAssertTrue(both[0].contains("Ta traduction") && both[0].contains("Modifier") && both[0].contains("<li>&lt;x&gt;</li>"))
        XCTAssertTrue(both.last?.contains("Refaire") == true && both.last?.contains("&lt;x&gt;") == false)
        XCTAssertFalse(FrenchRow.box(mine: ["x"], words: [], texts: [])?.contains("Traduction de l'IA") == true)
        XCTAssertNil(FrenchRow.box(mine: [], words: [], texts: ["\n "]))
        // Un point par sens, sans doubler le tiret de l'IA ni laisser de point vide.
        XCTAssertTrue(FrenchRow.box(mine: [], words: [], texts: ["- un\n\n・deux", "peut-être - trois"])?.contains("<ul class=\"senses\"><li>un</li><li>deux</li><li>peut-être - trois</li></ul>") == true)
        XCTAssertTrue(FrenchRow.isSingleWord("linteau"))
        XCTAssertFalse(FrenchRow.isSingleWord("date de livraison"))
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

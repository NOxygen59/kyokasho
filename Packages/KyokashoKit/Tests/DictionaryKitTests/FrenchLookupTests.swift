// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// PLAN-DICO-FR-001 : mot français touché → définitions du dictionnaire français → français (format du Wiktionnaire
/// `wty-fr-fr` : formes fléchies en entrées « non-lemma » qui renvoient au mot de base).
final class FrenchLookupTests: XCTestCase {
    var db: DictionaryDatabase!
    var translator: Translator!
    var french: LookupOptions!

    override func setUpWithError() throws {
        db = try DictionaryDatabase.inMemory()
        let rows: [[Any]] = [
            ["maison", "", "n fem", "n", 0, ["Bâtiment d'habitation."], 1, ""],
            ["maisons", "", "non-lemma", "n", 0, [["maison", ["plural"]], ["maison", ["redirected from maisons"]]], 2, ""],
            ["aller", "", "v", "v", 0, ["Se déplacer."], 3, ""],
            ["allait", "", "non-lemma", "v", 0, [["aller", ["imperfect indicative"]]], 4, ""],
            ["enduit", "", "n masc", "n", 0, ["Couche de mortier appliquée sur un mur."], 5, ""],
            ["linteau", "", "n masc", "n", 0, ["Pièce horizontale au-dessus d'une ouverture."], 6, ""],
            ["aujourd’hui", "", "adv", "adv", 0, ["Ce jour-ci."], 7, ""],
            ["Paris", "", "name", "", 0, ["Capitale de la France."], 8, ""],
        ]
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make(title: "wty-fr-fr", terms: rows))
        try DictionaryImporter(database: db).importDictionary(at: try FakeDictionary.make())
        translator = Translator(database: db)
        let all = try db.dictionaries()
        let frenchIds = FrenchLookup.dictionaryIds(in: all)
        XCTAssertEqual(frenchIds.count, 1)
        french = LookupOptions()
        french.excludedDictionaryIds = Set(all.compactMap(\.id)).subtracting(frenchIds)
    }

    func testExactWordShowsItsDefinition() throws {
        let results = try translator.findFrenchTerms("linteau de la fenêtre", options: french)
        XCTAssertEqual(results.first?.expression, "linteau")
        XCTAssertEqual(results.first?.matchedText, "linteau")
        XCTAssertEqual(results.first?.inflectionRules, [])
        XCTAssertTrue(results.first?.definitions.first?.glossaryJSON.contains("Pièce horizontale") == true)
    }

    func testInflectedFormFollowsRedirectOnce() throws {
        let plural = try translator.findFrenchTerms("maisons", options: french)
        XCTAssertEqual(plural.map(\.expression), ["maison"])
        XCTAssertEqual(plural.first?.matchedText, "maisons")
        XCTAssertEqual(plural.first?.inflectionRules, ["pluriel"], "l'étiquette « redirected from » est retirée")
        let verb = try translator.findFrenchTerms("allait", options: french)
        XCTAssertEqual(verb.map(\.expression), ["aller"])
        XCTAssertEqual(verb.first?.inflectionRules, ["imparfait indicatif"])
    }

    func testCapitalElisionAndApostrophes() throws {
        XCTAssertEqual(try translator.findFrenchTerms("Enduit", options: french).map(\.expression), ["enduit"])
        XCTAssertEqual(try translator.findFrenchTerms("l’enduit", options: french).map(\.expression), ["enduit"])
        XCTAssertEqual(try translator.findFrenchTerms("L'enduit", options: french).map(\.expression), ["enduit"])
        XCTAssertEqual(try translator.findFrenchTerms("aujourd'hui", options: french).map(\.expression), ["aujourd’hui"])
        XCTAssertEqual(try translator.findFrenchTerms("Paris", options: french).map(\.expression), ["Paris"])
        XCTAssertEqual(try translator.findFrenchTerms("ragréage", options: french), [], "mot absent : rien d'inventé")
    }

    /// Les deux recherches restent séparées : le japonais ne voit pas le dictionnaire français, et inversement.
    func testJapaneseAndFrenchDictionariesStayApart() throws {
        var japanese = LookupOptions()
        japanese.excludedDictionaryIds = FrenchLookup.dictionaryIds(in: try db.dictionaries())
        XCTAssertFalse(try translator.findTerms("食べる", options: japanese).isEmpty)
        XCTAssertTrue(try translator.findTerms("maison", options: japanese).isEmpty)
        XCTAssertTrue(try translator.findFrenchTerms("食べる", options: french).isEmpty)
    }

    func testWordsAndQueries() {
        let text = "Pose l'enduit sur le porte-fenêtre, puis 3 couches."
        XCTAssertEqual(FrenchLookup.words(in: text).map { String(text[$0]) },
                       ["Pose", "l'enduit", "sur", "le", "porte-fenêtre", "puis", "couches"])
        XCTAssertTrue(FrenchLookup.isFrenchQuery("  écrou de 12"))
        XCTAssertFalse(FrenchLookup.isFrenchQuery("食べる maison"))
        XCTAssertFalse(FrenchLookup.isFrenchQuery("12 mm"))
        XCTAssertTrue(FrenchLookup.isFrenchMonolingual(title: "wty-fr-fr"))
        XCTAssertTrue(FrenchLookup.isFrenchMonolingual(title: "kty-fr-fr [2025.08.12]"))
        XCTAssertFalse(FrenchLookup.isFrenchMonolingual(title: "JMdict (French) [2026-10-28]"))
        XCTAssertEqual(FrenchLookup.label("present imperative/indicative"), "présent impératif/indicatif")
        XCTAssertNil(FrenchLookup.redirects(#"["Bâtiment."]"#))
        XCTAssertNil(FrenchLookup.redirects(#"[{"type":"structured-content","content":"x"}]"#))
    }
}

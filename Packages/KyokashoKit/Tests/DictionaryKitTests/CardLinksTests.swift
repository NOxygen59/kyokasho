// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Fiches reliées (maquette du 27/12/2026) : lecture de chaque kanji, étiquettes en français, tracés, liens et leur affichage.
final class CardLinksTests: XCTestCase {
    private func split(_ word: String, _ reading: String, _ known: [String: [String]]) -> [String] {
        KanjiReadings.pieces(of: word, reading: reading, known: known).map { "\($0.kanji)=\($0.reading)/\($0.label ?? "-")" }
    }

    func testEachKanjiGetsItsPartOfTheReading() {
        XCTAssertEqual(split("部屋", "へや", ["部": ["ブ", "-べ"], "屋": ["オク", "や"]]), ["部=へ/-べ", "屋=や/や"])
        XCTAssertEqual(split("天井", "てんじょう", ["天": ["テン", "あまつ"], "井": ["セイ", "ショウ", "い"]]), ["天=てん/テン", "井=じょう/ショウ"])
        XCTAssertEqual(split("学校", "がっこう", ["学": ["ガク"], "校": ["コウ"]]), ["学=がっ/ガク", "校=こう/コウ"])
        XCTAssertEqual(split("書留", "かきとめ", ["書": ["ショ", "か.く"], "留": ["リュウ", "と.める"]]), ["書=かき/か.く", "留=とめ/と.める"])
        XCTAssertEqual(split("作る", "つくる", ["作": ["サク", "つく.る"]]), ["作=つく/つく.る"])
        let life = ["生": ["セイ", "う.まれる", "う.む", "なま", "い.きる"]]
        XCTAssertEqual(split("生み出す", "うみだす", life.merging(["出": ["だ.す"]]) { $1 }), ["生=う/う.む", "出=だ/だ.す"])
        XCTAssertEqual(split("生ぬるい", "なまぬるい", life), ["生=なま/なま"])
        XCTAssertEqual(split("生きる", "いきる", life), ["生=い/い.きる"])
        XCTAssertEqual(split("人々", "ひとびと", ["人": ["ジン", "ひと"]]), ["人=ひと/ひと", "人=びと/ひと"])
    }

    /// Une lecture devinée serait apprise fausse.
    func testAnUnsureSplitGivesNothing() {
        XCTAssertEqual(split("大人", "おとな", ["大": ["ダイ", "おお"], "人": ["ジン", "ひと"]]), [])
        XCTAssertEqual(split("部屋", "へや", [:]), [])
        // Deux partages possibles : あ|ああ et ああ|あ.
        XCTAssertEqual(split("亜阿", "あああ", ["亜": ["ア", "アア"], "阿": ["ア", "アア"]]), [])
        XCTAssertEqual(split("今日", "きょう", ["今": ["コン", "いま"], "日": ["ニチ", "ひ"]]), [])
        // Un seul kanji : sa lecture est sûre, même absente de KANJIDIC.
        XCTAssertEqual(split("井", "ど", ["井": ["セイ"]]), ["井=ど/-"])
    }

    func testTagsAreSaidInPlainFrench() {
        func line(_ codes: String) -> (String, [String]) {
            let line = WordTags.line(codes.split(separator: " ").map { TagRow(name: String($0), category: "", order: 0, notes: "", score: 0) })
            return (line.text, line.others.map(\.name))
        }
        XCTAssertEqual(line("n ⭐ ichi news1k").0, "nom · très courant")
        XCTAssertEqual(line("v5r vt ⭐ news20k spec").0, "verbe, transitif · courant")
        XCTAssertEqual(line("v1 vt vi").0, "verbe")
        XCTAssertEqual(line("★ priority\u{A0}form").0, "courant")
        XCTAssertEqual(line("1 n archit").0, "nom")
        XCTAssertEqual(line("1 n archit").1, ["archit"], "Un code inconnu reste une étiquette")
        XCTAssertEqual(line("ichi news1k").0, "", "Sans ⭐, rien n'est dit de la fréquence")
    }

    private let drawings = KanjiDrawings(Data("# crédit\n部\t咅 ⻏邑\tM1,2c3,4|M5,6\n一\t\tM11,54\n食\tx\n".utf8))

    func testDrawingsAreFoundByLine() {
        let one = drawings.drawing(of: "部")
        XCTAssertEqual(one?.strokes, ["M1,2c3,4", "M5,6"])
        XCTAssertEqual(one?.parts.map(\.shown), ["咅", "⻏"])
        XCTAssertEqual(one?.parts.map(\.kanji), ["咅", "邑"])
        XCTAssertEqual(drawings.drawing(of: "一")?.parts, [])
        for absent in ["咅", "crédit", "", "部屋", "食"] { XCTAssertNil(drawings.drawing(of: absent), absent) }
    }

    /// Codé ou non : sous iOS 16, `URLComponents` refusait le second.
    func testLinkValue() {
        for href in ["?query=%E7%9B%B8%E6%92%B2&primary_reading=%E3%81%99%E3%82%82%E3%81%86", "?query=相撲&primary_reading=すもう"] {
            XCTAssertEqual(GlossaryRenderer.linkValue("query", in: href), "相撲")
            XCTAssertEqual(GlossaryRenderer.linkValue("primary_reading", in: href), "すもう")
        }
        XCTAssertEqual(GlossaryRenderer.linkValue("query", in: "?query=100%&x"), "100%")
        XCTAssertEqual(GlossaryRenderer.linkValue("query", in: "?x=1&%71uery=a%26b%23c#note&query=non"), "a&b#c")
        for href in ["https://exemple.fr/?query=相撲", "?=", "?", "?query", "?query&query=non", "?x=1#a&query=non", ""] { XCTAssertNil(GlossaryRenderer.linkValue("query", in: href)) }
    }

    private func database() throws -> (DictionaryDatabase, [DictionaryInfo]) {
        let database = try DictionaryDatabase.inMemory()
        func add(_ title: String, terms: [[Any]] = [], kanji: [[Any]] = []) throws {
            let archive = try FakeDictionary.make(title: title, terms: terms, kanji: kanji)
            defer { try? FileManager.default.removeItem(at: archive) }
            try DictionaryImporter(database: database).importDictionary(at: archive)
        }
        let near: [String: Any] = ["type": "structured-content", "content": [
            ["tag": "ul", "data": ["content": "glossary"], "content": [["tag": "li", "content": "room"]]] as [String: Any],
            ["tag": "div", "data": ["content": "xref"], "content": [["tag": "a", "href": "?query=%E9%83%A8%E5%B1%80&primary_reading=%E3%81%B6%E3%81%8D%E3%82%87%E3%81%8F", "content": "部局"] as [String: Any],
                                                                     ["tag": "div", "data": ["content": "xref-glossary"], "content": "bureau"] as [String: Any]]] as [String: Any],
            ["tag": "div", "data": ["content": "antonym"], "content": [["tag": "a", "href": "?query=%E5%BB%8A%E4%B8%8B", "content": "廊下"] as [String: Any],
                                                                        ["tag": "div", "data": ["content": "antonym-glossary"], "content": "corridor"] as [String: Any]]] as [String: Any]]]
        try add("Jitendex.org", terms: [["部屋", "へや", "★", "", 200, [near], 1, ""]])
        try add("JMdict (French)", terms: [
            ["部屋", "へや", "n", "", 1_999_800, ["chambre", "pièce"], 1, "⭐ ichi news1k"], ["部局", "ぶきょく", "n", "", 1_999_800, ["service"], 2, "⭐ news9k"],
            ["一部", "いちぶ", "n", "", 1_999_800, ["une partie"], 3, "⭐ ichi news2k"], ["恥部", "ちぶ", "n", "", -200, ["parties"], 4, ""]])
        try add("KANJIDIC (French)", kanji: [
            ["部", "ブ", "-べ", "", ["partie", "bureau", "service"], ["strokes": "11"]], ["屋", "オク", "や", "", ["toit", "maison"], [String: String]()],
            ["邑", "ユウ", "むら", "", ["village"], [String: String]()], ["局", "キョク", "", "", ["bureau"], [String: String]()], ["一", "イチ", "ひと-", "", ["un"], [String: String]()]])
        try add("KANJIDIC", kanji: [["部", "ブ", "-べ", "", ["section"], [String: String]()]])
        return (database, try database.dictionaries())
    }

    func testAWordLeadsToItsKanjiAndItsNeighbours() throws {
        let (database, dictionaries) = try database()
        let links = CardLinks(database: database, dictionaries: dictionaries)
        let term = try XCTUnwrap(Translator(database: database).findTerms("部屋", options: LookupOptions()).first)
        let found = try links.links(of: term)
        XCTAssertEqual(found.kanji.map(\.reading), ["へ", "や"])
        XCTAssertEqual(found.kanji.map(\.meaning), ["partie, bureau", "toit, maison"])
        XCTAssertEqual(found.near.map(\.expression), ["部局", "廊下"])
        XCTAssertEqual(found.near.map(\.gloss), ["service", "corridor"], "Le sens français d'abord ; sinon celui du renvoi")
        XCTAssertEqual(found.near.map(\.isOpposite), [false, true])
        let rows = GlossaryRenderer().rows(found)
        XCTAssertTrue(rows["l-0-0"]?.contains("data-kanji=\"部\"") == true && rows["l-0-0"]?.contains("へ") == true)
        XCTAssertTrue(rows["l-2-0"]?.contains("contraire : corridor") == true)

        let page = GlossaryRenderer().page(word: [term], source: "JMdict (French)", dictionaries: [])
        XCTAssertTrue(page.contains("nom · très courant"))
        XCTAssertTrue(page.contains("<div class=\"gloss short\">chambre, pièce</div>"))
        XCTAssertFalse(page.contains("news1k"))
    }

    func testAKanjiLeadsToItsPartsReadingsAndWords() throws {
        let (database, dictionaries) = try database()
        let links = CardLinks(database: database, dictionaries: dictionaries)
        let kanji = try XCTUnwrap(Translator(database: database).findKanji("部"))
        let found = try links.links(of: kanji, drawing: drawings.drawing(of: "部"))
        XCTAssertEqual(found.parts.map(\.meaning), ["", "village"])
        XCTAssertEqual(found.words.map(\.expression).prefix(3), ["部屋", "一部", "部局"], "Les plus lus d'abord")
        XCTAssertEqual(found.words.last?.expression, "恥部")
        XCTAssertEqual(found.readings.map(\.label), ["ブ", "-べ"], "Deux dictionnaires, une seule fois chaque lecture")
        XCTAssertEqual(found.readings.map(\.word?.expression), ["一部", "部屋"])
        let rows = GlossaryRenderer().rows(found, known: ["部局"])
        XCTAssertTrue(rows["l-0-0"]?.contains("class=\"strokes\"") == true)
        XCTAssertTrue(rows["l-0-0"]?.contains("<div class=\"tile\"><b lang=\"ja\">咅") == true, "Un composant inconnu ne s'ouvre pas")
        XCTAssertTrue(rows["l-0-0"]?.contains("data-kanji=\"邑\"><b lang=\"ja\">⻏") == true)
        XCTAssertTrue(rows["l-0-0"]?.components(separatedBy: "</details>").last?.contains("Ulrich Apel") == true, "Crédit visible, dessin fermé")
        XCTAssertNil(GlossaryRenderer().rows(found, known: nil)["l-2-0"], "Livres pas encore lus : la liste attend, elle ne change pas d'ordre")
        XCTAssertNotNil(GlossaryRenderer().rows(found)["l-2-0"], "Aucun livre : la liste est là tout de suite")
        let words = try XCTUnwrap(rows["l-2-0"])
        XCTAssertLessThan(try XCTUnwrap(words.range(of: "部局")).lowerBound, try XCTUnwrap(words.range(of: "部屋")).lowerBound, "Ceux des livres d'abord")
        XCTAssertEqual(GlossaryRenderer().reading("-べ"), "べ")
        XCTAssertEqual(GlossaryRenderer().reading("つく.る"), "つく<span class=\"oku\">る</span>")
        for row in rows.values { XCTAssertFalse(row.contains("<button"), "Un bouton serait pris pour une traduction") }

        let page = GlossaryRenderer().page(kanji: kanji)
        XCTAssertTrue(page.contains("<div class=\"meaning\">partie, bureau, service</div>"))
        XCTAssertTrue(page.contains("section") && page.contains("11 traits"))
    }

    func testBookQuotesShowTheWordOneAtATime() throws {
        let text = "この<部屋>を塗った。"
        let mark = try XCTUnwrap(WordExamples.place(of: "塗る", in: text))
        XCTAssertEqual(text[mark], "塗った")
        XCTAssertNil(WordExamples.place(of: "塗る", in: "塗装した。"))
        let quote = BookQuote(text: text, mark: mark, place: "Livre · p. 3", open: "Ouvrir la p. 3")
        let row = try XCTUnwrap(GlossaryRenderer().row([quote, quote], pages: 5)["l-1-0"])
        XCTAssertTrue(row.contains("&lt;部屋&gt;を<em>塗った</em>。"))
        XCTAssertTrue(row.contains("Dans tes livres · 5 pages") && row.contains("data-page=\"0\"") && row.contains("class=\"act next\""))
        XCTAssertEqual(row.components(separatedBy: " hidden>").count, 2)
        XCTAssertEqual(GlossaryRenderer().row([], pages: 0), [:])
        XCTAssertFalse(try XCTUnwrap(GlossaryRenderer().row([BookQuote(text: text, mark: mark, place: "", open: nil)], pages: 1)["l-1-0"]).contains("class=\"act\""))
    }
}

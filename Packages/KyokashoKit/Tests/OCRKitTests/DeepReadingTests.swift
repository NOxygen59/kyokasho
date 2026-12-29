// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
@testable import OCRKit
import XCTest

/// LECTURE-DUO-001 : règles de la lecture à deux, sans modèle. Textes inventés.
final class DeepReadingTests: XCTestCase {
    private typealias D = DeepReading
    private func zone(_ kind: String, _ text: String) -> D.Zone { D.Zone(kind: kind, box: [0, 0, 500, 500], text: text) }
    private func merge(_ zones: [D.Zone], _ second: [Int: D.Reading]?, wanted: [Int] = [0]) -> D.Result {
        D.merge(.init(state: .ok, zones: zones, wanted: wanted, second: second))
    }

    func testZonesReadsCompleteReply() throws {
        let found = try XCTUnwrap(D.zones(#"```json\#n[{"bbox":[1,2,3,4],"category":"text","content":"床"}]```"#))
        XCTAssertEqual(found.zones, [D.Zone(kind: "text", box: [1, 2, 3, 4], text: "床")])
        XCTAssertFalse(found.repaired)
    }

    func testZonesKeepsWholeZonesOfCutReply() throws {
        let found = try XCTUnwrap(D.zones(#"[{"bbox":[1,2,3,4],"category":"text","content":"床"},{"bbox":[5,6,7"#))
        XCTAssertEqual(found.zones.count, 1)
        XCTAssertTrue(found.repaired)
        XCTAssertNil(D.zones("désolé"))
    }

    /// Page entière jetée à chaque relecture pour un « n » oublié (manuel de grammaire, 27/12/2026).
    func testLostLineBreakBeforeLatinLetters() throws {
        func text(_ raw: String) -> String? { D.zones(#"[{"bbox":[1,2,3,4],"category":"text","content":""# + raw + #""}]"#)?.zones.first?.text }
        XCTAssertEqual(text(#"森だ。\jikan da.\nIt is time."#), "森だ。\njikan da.\nIt is time.")
        XCTAssertEqual(text(#"森だ。\tanaka san"#), "森だ。\ntanaka san")          // `\t` valide, mais il avalait la lettre
        XCTAssertEqual(text(#"森だ。\banira"#), "森だ。\nbanira")
        XCTAssertEqual(text(#"森だ。\uchi da"#), "森だ。\nuchi da")
        XCTAssertEqual(text(#"森だ。\nani ga"#), "森だ。\nani ga")          // rien à deviner : le « n » est là
        XCTAssertEqual(text(#"森\u3060\t「a」\"b\"\\n\/"#), "森だ\t「a」\"b\"\\n/")
        XCTAssertEqual(text(#"x = \alpha + \frac"#), "x = \\alpha + \u{c}rac")
        XCTAssertNil(D.zones(#"[{"bbox":[1,2,3,4],"content":"森\"#))
    }

    /// La même image redonne la même réponse : une page ratée ou à trous est relue à une autre taille, et la meilleure est gardée.
    func testAnotherSizeWhenPageIsNotWhole() async throws {
        let whole = #"[{"bbox":[1,2,3,4],"category":"text","content":"森"},{"bbox":[1,5,3,6],"category":"text","content":"木"}]"#
        let holed = #"[{"bbox":[1,2,3,4],"category":"text","content":"森"},{"bbox":[1,5,3,6],"category":"text","content":""}]"#
        func run(_ replies: [D.Reading]) async throws -> (asked: [Int], zones: Int?) {
            var asked: [Int] = []
            let found = try await D.structure(sides: [2, 1]) { side in asked.append(side); return replies[asked.count - 1] }
            return (asked, found.map { $0.zones.filter { !$0.text.isEmpty }.count })
        }
        let ok = D.Reading(text: whole, state: .ok), hole = D.Reading(text: holed, state: .ok), loop = D.Reading(text: whole, state: .loop), blank = D.Reading(text: "[]", state: .ok)
        var got = try await run([ok]); XCTAssertEqual(got.asked, [2]); XCTAssertEqual(got.zones, 2)
        got = try await run([loop, ok]); XCTAssertEqual(got.asked, [2, 1]); XCTAssertEqual(got.zones, 2)
        got = try await run([hole, ok]); XCTAssertEqual(got.zones, 2)
        got = try await run([hole, loop]); XCTAssertEqual(got.zones, 1, "mieux vaut la lecture à trous que rien")
        got = try await run([blank, blank]); XCTAssertEqual(got.zones, 0, "page blanche")
        got = try await run([blank, hole]); XCTAssertEqual(got.zones, 1)
        got = try await run([loop, loop]); XCTAssertNil(got.zones)
    }

    func testZonesRefusesBadBoxes() throws {
        let found = try XCTUnwrap(D.zones(#"[{"bbox":[10,2,3,4]},{"bbox":[0,0,2000,5]},{"bbox":[1,2]},{"bbox":"x"},7]"#))
        XCTAssertEqual(found.zones, [])
        XCTAssertEqual(found.refused, 5)
    }

    /// Le kit choisit seul : tout si la page a du vertical, sinon tableaux et furigana ; jamais une image.
    func testWanted() {
        let book = [zone("text", "a"), zone("table", ""), zone("image", ""), zone("text", "b")]
        XCTAssertEqual(D.wanted(book) { $0.text == "b" }, [1, 3])
        XCTAssertEqual(D.wanted([zone("image", ""), zone("vertical_text", "a"), zone("text", "b")]) { _ in false }, [1, 2])
        XCTAssertEqual(D.wanted([zone("image", "")]) { _ in true }, [])
    }

    func testLoops() {
        XCTAssertTrue(D.loops("前書き" + String(repeating: "天井の高さ、", count: 12)))
        XCTAssertFalse(D.loops("あああああああああああああああ！"))
        XCTAssertFalse(D.loops(String(repeating: "・", count: 240)))
        XCTAssertFalse(D.loops("天井の高さは二千四百ミリ以上とする。"))
        XCTAssertFalse(D.loops(""))
        XCTAssertEqual(D.withoutLoop("前書き" + String(repeating: "天井", count: 9)), "前書き天井")
        XCTAssertEqual(D.withoutLoop("天井"), "天井")
    }

    func testGridKeepsMergedCells() throws {
        let grid = try XCTUnwrap(D.grid("<fcel>階<fcel>面積<lcel><nl><ucel><fcel>床<fcel>壁 & 窓<nl>"))
        XCTAssertEqual(grid.cells, [["階", "面積", "面積"], ["階", "床", "壁 & 窓"]])
        XCTAssertEqual(grid.html, "<table><tr><td rowspan=\"2\">階</td><td colspan=\"2\">面積</td></tr><tr><td>床</td><td>壁 &amp; 窓</td></tr></table>")
        // Le rendu de l'app retrouve les mêmes cases.
        XCTAssertEqual(D.cells(html: grid.html), grid.cells)
    }

    func testGridRefusesUnevenRowsAndOrphans() {
        XCTAssertNil(D.grid("<fcel>a<fcel>b<nl><fcel>c<nl>"))
        XCTAssertNil(D.grid("<lcel><fcel>a<nl>"))
        XCTAssertNil(D.grid("<ucel><nl>"))
        XCTAssertNil(D.grid("pas un tableau"))
    }

    /// Une ligne entièrement couverte par la précédente disparaîtrait à l'affichage : texte répété à la place.
    func testGridRepeatsTextWhenARowWouldVanish() throws {
        let grid = try XCTUnwrap(D.grid("<fcel>a<fcel>b<nl><ucel><ucel><nl><fcel>c<fcel>d<nl>"))
        XCTAssertFalse(grid.html.contains("rowspan"))
        XCTAssertEqual(D.cells(html: grid.html), grid.cells)
    }

    func testTableReplacedAndDisagreementCounted() {
        let old = zone("table", "<table><tr><td>床</td><td>80</td></tr></table>")
        let same = merge([old], [0: .init(text: "<fcel>床<fcel>80<nl>", state: .ok)])
        XCTAssertEqual(same.doubts, 0)
        let other = merge([old], [0: .init(text: "<fcel>床<fcel>90<nl>", state: .ok)])
        XCTAssertEqual(other.doubts, 1)
        XCTAssertTrue(other.markdown.contains("90"))
        // Forme différente ou tableau d'OvisOCR3 illisible : signalé, jamais muet.
        XCTAssertEqual(merge([zone("table", "")], [0: .init(text: "<fcel>床<nl>", state: .ok)]).doubts, 1)
    }

    /// Une relecture coupée, en boucle, absente ou trouée ne remplace jamais le texte d'OvisOCR3.
    func testUnsoundReadingNeverReplaces() {
        let vertical = [zone("vertical_text", "天井の高さを測る")]
        for second in [[0: D.Reading(text: "違う", state: .cut)], [0: .init(text: "違う", state: .loop)], [:], nil,
                       [0: .init(text: "全然関係ない文章", state: .ok)], [0: .init(text: "", state: .ok)]] {
            let result = merge(vertical, second)
            XCTAssertEqual(result.markdown, "天井の高さを測る")
            XCTAssertEqual(result.doubts, 1)
        }
        let table = merge([zone("table", "<table><tr><td>床</td></tr></table>")], [0: .init(text: "<fcel>a<fcel>b<nl><fcel>c<nl>", state: .ok)])
        XCTAssertTrue(table.markdown.contains("床"))
        XCTAssertEqual(table.doubts, 1)
    }

    func testVerticalTakesSecondReadingAndRubies() {
        let result = merge([zone("vertical_text", "井天の高さを測る")], [0: .init(text: "<ruby>天井<rt>てんじょう</rt></ruby>の高さを測る", state: .ok)])
        XCTAssertEqual(result.markdown, "天井の高さを測る")
        XCTAssertEqual(result.rubies, [D.Ruby(base: "天井", reading: "てんじょう")])
        // Colonnes lues dans un tout autre ordre : accepté, mais signalé.
        let moved = merge([zone("vertical_text", "かきくけこあいうえお")], [0: .init(text: "あいうえおかきくけこ", state: .ok)])
        XCTAssertEqual(moved.markdown, "あいうえおかきくけこ")
        XCTAssertEqual(moved.doubts, 1)
    }

    /// Texte horizontal : celui d'OvisOCR3 reste ; Paddle n'apporte que les furigana, et retire ceux qui s'y sont glissés.
    func testHorizontalKeepsFirstReading() {
        let result = merge([zone("text", "まいらど\n舞良戸を開ける")], [0: .init(text: "<ruby>舞良戸<rt>まいらど</rt></ruby>を閉ける", state: .ok)])
        XCTAssertEqual(result.markdown, "舞良戸を開ける")
        XCTAssertEqual(result.rubies, [D.Ruby(base: "舞良戸", reading: "まいらど")])
        // Une vraie ligne de kana, que Paddle voit aussi comme du texte, reste.
        let real = merge([zone("text", "まいらど\n舞良戸")], [0: .init(text: "まいらど\n<ruby>舞良戸<rt>まいらど</rt></ruby>", state: .ok)])
        XCTAssertEqual(real.markdown, "まいらど\n舞良戸")
    }

    /// Un furigana dont le mot n'est pas dans la zone ne supprime aucune ligne.
    func testUnrelatedRubyRemovesNothing() {
        let result = merge([zone("text", "きょう\n明日")], [0: .init(text: "<ruby>今日<rt>きょう</rt></ruby>", state: .ok)])
        XCTAssertEqual(result.markdown, "きょう\n明日")
        XCTAssertEqual(result.rubies, [])
        // Le mot est dans la zone, mais loin : la ligne peut être un vrai texte.
        let far = merge([zone("text", "きょう\n読みなさい\n今日は晴れ")], [0: .init(text: "読みなさい\n<ruby>今日<rt>きょう</rt></ruby>は晴れ", state: .ok)])
        XCTAssertEqual(far.markdown, "きょう\n読みなさい\n今日は晴れ")
    }

    /// Une lecture à laquelle il manque du texte le dit : elle ne remplacera pas une lecture existante.
    func testIncompleteReading() {
        func incomplete(_ zones: [D.Zone], _ pictures: [Int: D.Reading] = [:]) -> Bool {
            D.merge(.init(state: .ok, zones: zones, pictures: pictures)).incomplete
        }
        XCTAssertFalse(incomplete([zone("text", "床"), zone("image", "")], [1: .init(text: "図", state: .ok)]))
        XCTAssertFalse(incomplete([zone("image", "")], [0: .init(text: "", state: .ok)]))
        XCTAssertTrue(incomplete([]))
        XCTAssertTrue(incomplete([zone("text", "床"), zone("text", " ")]))
        // Un dessin sans texte fait inventer l'IA jusqu'à la limite : la page entière était refusée (7 pages du manuel, 18/12).
        XCTAssertFalse(incomplete([zone("text", "床"), zone("image", "")], [1: .init(text: String(repeating: "0", count: 900), state: .cut)]))
        XCTAssertFalse(incomplete([zone("text", "床"), zone("image", "")]))  // image trop petite pour être découpée
        XCTAssertEqual(D.merge(.init(state: .ok, zones: [zone("text", "床"), zone("image", "")])).doubts, 1)
        // Rien que des dessins, dont un raté : des balises seules ne remplacent jamais une vraie lecture.
        XCTAssertTrue(incomplete([zone("image", "")], [0: .init(text: "000", state: .cut)]))
        XCTAssertTrue(incomplete([zone("image", "")], [0: .init(text: "The image does not contain any text.", state: .ok)]))
        // Un bout de légende d'une lecture coupée non plus, sauf si un autre dessin ou le texte de la page est bien lu.
        XCTAssertTrue(incomplete([zone("image", "")], [0: .init(text: "図", state: .cut)]))
        XCTAssertTrue(incomplete([zone("image", "")], [0: .init(text: "図面\n図面", state: .loop)]))
        XCTAssertFalse(incomplete([zone("image", ""), zone("image", "")], [0: .init(text: "図", state: .cut), 1: .init(text: "断面図", state: .ok)]))
        var refused = D.Exchange(state: .ok, zones: [zone("text", "床")])
        refused.refused = 1
        XCTAssertTrue(D.merge(refused).incomplete)
    }

    func testPictureKeepsOnlyRealText() {
        func text(_ text: String, _ state: D.State = .ok) -> String { D.pictureText(.init(text: text, state: state)) }
        XCTAssertEqual(text("丸鋼\nかすがい"), "丸鋼\nかすがい")
        XCTAssertEqual(text("LDK"), "LDK")
        XCTAssertEqual(text("W=1000\nH=600"), "W=1000\nH=600")
        for invented in ["The image does not contain any text.", "The quick brown fox jumps over the lazy dog.", "1000", "10\n10", "T", ""] {
            XCTAssertEqual(text(invented), "", invented)
        }
        XCTAssertEqual(text("180. 181. 182.", .cut), "")
        XCTAssertTrue(D.loops("1" + String(repeating: "0", count: 48)))
        XCTAssertFalse(D.loops(String(repeating: "<td>0</td>", count: 60)))
        XCTAssertEqual(text("断面図 Section of the external wall"), "断面図 Section of the external wall")
        XCTAssertEqual(text("溶接\n溶接部\n溶接金属\n溶接部\n溶接金属", .loop), "溶接\n溶接部\n溶接金属")
    }

    /// Un signe ou une virgule qui change dans une case est un doute ; une grille qui perd le texte est refusée.
    func testTableValues() {
        func table(_ old: String, _ new: String) -> D.Result {
            merge([zone("table", "<table><tr><td>\(old)</td></tr></table>")], [0: .init(text: new, state: .ok)])
        }
        XCTAssertEqual(table("−5", "<fcel>5<nl>").doubts, 1)
        XCTAssertEqual(table("1.5", "<fcel>15<nl>").doubts, 1)
        XCTAssertEqual(table("−5 m", "<fcel>-5m<nl>").doubts, 0)
        let lost = table("天井の高さと床の面積", "<fcel>天<nl>")
        XCTAssertTrue(lost.markdown.contains("床の面積"))
        XCTAssertEqual(lost.doubts, 1)
        // Un long libellé gardé ne cache pas un prix perdu.
        let price = merge([zone("table", "<table><tr><td>天井の高さと床の面積</td><td>500円</td></tr></table>")],
                          [0: .init(text: "<fcel>天井の高さと床の面積<nl>", state: .ok)])
        XCTAssertTrue(price.markdown.contains("500円"))
        XCTAssertEqual(price.doubts, 1)
        let emptied = merge([zone("table", "<table><tr><td>天井の高さと床の面積</td><td>500円</td></tr></table>")],
                            [0: .init(text: "<fcel>天井の高さと床の面積<ecel><nl>", state: .ok)])
        XCTAssertTrue(emptied.markdown.contains("500円"))
        XCTAssertEqual(emptied.doubts, 1)
    }

    /// Page finale : la grille d'OvisOCR3 reste dès qu'une de ses cases manque dans celle de Paddle.
    func testTableKeepsEveryCell() {
        func page(_ old: [String], _ new: String) -> D.Result {
            merge([zone("table", "<table><tr>" + old.map { "<td>\($0)</td>" }.joined() + "</tr></table>")], [0: .init(text: new + "<nl>", state: .ok)])
        }
        for (old, new) in [
            (["大人", "1500円", "子供", "500円"], "<fcel>大人<fcel>1500円<fcel>子供<ecel>"),
            (["500人", "1500円", "500円"], "<fcel>500人 1500円<ecel><ecel>"),
            (["500人", "1500円", "500円"], "<fcel>500人 1500円<lcel><lcel>"),
            (["一億", "五百円"], "<fcel>一億五百円<ecel>"),
            (["入場料金", "500円"], "<fcel>入場料金<lcel>"),
            (["大人料金", "1500円", "子供料金", "500円"], "<fcel>大人<fcel>料金<fcel>1500円<fcel>子供<fcel>料金"),
            (["可能", "不可能"], "<ecel><fcel>不可能1"),
            (["施設利用可", "施設利用不可"], "<fcel>施設利用不可"),
            (["大人用料金表", "小人用料金表"], "<fcel>小人用料金表"),
            (["東京駅東口", "東京駅西口"], "<fcel>東京駅出口"),
            (["東京駅東口", "東京駅西口"], "<fcel>東京駅出口<lcel>"),
        ] {
            let result = page(old, new)
            XCTAssertEqual(AILayout.rows(result.markdown).joined().map(\.text), old, new)
            XCTAssertGreaterThan(result.doubts, 0, new)
        }
        // Simple différence de lecture, à la même place : Paddle l'emporte, le doute est compté.
        for (old, new, text) in [(["床", "500円"], "<fcel>床<fcel>600円", "600円"), (["レトルト漬け物", "床"], "<fcel>レトルト潰け物<fcel>床", "潰")] {
            XCTAssertTrue(page(old, new).markdown.contains(text))
            XCTAssertGreaterThan(page(old, new).doubts, 0)
        }
    }

    /// Échange relu du disque : toute boîte ou tout numéro faux le rend inutilisable, sans jamais arrêter l'app.
    func testDamagedExchangeIsRefused() {
        XCTAssertTrue(D.Exchange(state: .ok, zones: [zone("text", "a")], wanted: [0]).isUsable)
        XCTAssertTrue(D.Exchange(state: .ok, zones: []).isUsable)
        for box in [[], [1, 2, 3], [0, 0, Int.max, 5], [-1, 0, 5, 5], [5, 5, 5, 9]] {
            XCTAssertFalse(D.Exchange(state: .ok, zones: [.init(kind: "text", box: box, text: "")]).isUsable)
        }
        XCTAssertFalse(D.Exchange(state: .ok, zones: [], wanted: [0]).isUsable)
        XCTAssertFalse(D.Exchange(state: .cut, zones: []).isUsable)
        var other = D.Exchange(state: .ok, zones: [])
        other.version = 99
        XCTAssertFalse(other.isUsable)
        other = .init(state: .ok, zones: [])
        other.refused = 2
        XCTAssertFalse(other.isUsable)
        other = .init(state: .ok, zones: [zone("image", "")])
        for wrong in [Int.max, -1] {
            other.refused = wrong
            XCTAssertFalse(other.isUsable)
        }
    }

    func testRubiesAreChecked() {
        XCTAssertEqual(D.rubies("<ruby>漢<rt>かん</rt></ruby><ruby>字<rt>じ</rt></ruby>"), [D.Ruby(base: "漢字", reading: "かんじ")])
        XCTAssertEqual(D.rubies("<ruby>漢<rt>kan</rt></ruby><ruby>かな<rt>かな</rt></ruby><ruby>床<rt>ながすぎるよみ</rt></ruby>"), [])
    }

    func testMarkdownIsReadByTheAppLayout() {
        let zones = [zone("doc_title", "床"), D.Zone(kind: "image", box: [1, 2, 3, 4], text: ""), zone("paragraph_title", "壁")]
        let result = D.merge(.init(state: .ok, zones: zones, pictures: [1: .init(text: "図", state: .ok)]))
        XCTAssertEqual(AILayout.blocks(result.markdown), [.heading(level: 1, text: "床"), .figure(left: 1, top: 2, right: 3, bottom: 4),
                                                          .paragraph("図"), .heading(level: 2, text: "壁")])
        XCTAssertEqual(result.doubts, 0)
        // Image non lue : la figure reste, le manque est compté.
        XCTAssertEqual(D.merge(.init(state: .cut, zones: zones)).doubts, 2)
    }

    // MARK: Furigana par l'image

    /// Deux lignes de carrés ; `ruby` : petite ligne collée au-dessus d'un mot de la seconde.
    private func page(ruby: Bool, slope: Double = 0, pale: Bool = false) -> CGImage {
        let w = 800, h = 200
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        func block(_ x: Int, _ top: Int, _ width: Int, _ height: Int, _ gray: Double) {
            c.setFillColor(gray: gray, alpha: 1)
            c.fill(CGRect(x: x, y: h - top - height + Int(slope * Double(x)), width: width, height: height))
        }
        for x in stride(from: 10, to: 780, by: 34) { block(x, 20, 30, 30, 0.1); block(x, 110, 30, 30, 0.1) }
        if ruby { for x in stride(from: 112, to: 176, by: 16) { block(x, 92, 13, 13, pale ? 0.85 : 0.1) } }
        return c.makeImage()!
    }

    func testRubyDetector() {
        XCTAssertTrue(RubyDetector.hasRuby(page(ruby: true)))
        XCTAssertTrue(RubyDetector.hasRuby(page(ruby: true, slope: 0.02)))
        XCTAssertFalse(RubyDetector.hasRuby(page(ruby: false)))
        XCTAssertFalse(RubyDetector.hasRuby(page(ruby: false, slope: 0.02)))
        // L'encre pâle du verso n'est pas un furigana.
        XCTAssertFalse(RubyDetector.hasRuby(page(ruby: true, pale: true)))
    }
}

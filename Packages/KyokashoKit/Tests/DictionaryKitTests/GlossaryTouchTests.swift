// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

#if os(macOS)
import WebKit
import XCTest
@testable import DictionaryKit

/// Le vrai script des fiches, dans un vrai WebKit : le mot envoyé quand on touche le début de `touched`.
/// `glossary_hit_testing.cjs` rejoue le même script sans mise en page et ne voit donc pas les blocs voisins.
@MainActor
final class GlossaryTouchTests: XCTestCase {
    private final class Receiver: NSObject, WKScriptMessageHandler {
        var messages: [[String: Any]] = []
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            messages.append(message.body as? [String: Any] ?? [:])
        }
    }

    private func touch(_ touched: String, then second: String? = nil, in html: String) async throws -> [String: Any] {
        let receiver = Receiver(), configuration = WKWebViewConfiguration()
        configuration.userContentController.add(receiver, name: "kyokasho")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        view.loadHTMLString("<html><head><style>\(GlossaryRenderer.baseCSS)</style></head><body>\(html)<script>\(GlossaryRenderer.script)</script></body></html>",
                            baseURL: nil)
        func click(_ touched: String) -> String { """
        (()=>{if(document.readyState!=='complete')return false;
        const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);let n;
        while(n=w.nextNode()){const i=n.textContent.indexOf('\(touched)');if(i<0||n.parentElement.tagName==='SCRIPT')continue;
        const r=document.createRange();r.setStart(n,i);r.setEnd(n,i+1);const b=r.getBoundingClientRect(),x=b.left+b.width*.4,y=b.top+b.height/2;
        document.elementFromPoint(x,y).dispatchEvent(new MouseEvent('click',{bubbles:true,clientX:x,clientY:y}));return true}return false})()
        """ }
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            if (try? await view.evaluateJavaScript(click(touched))) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        if let second { _ = try await view.evaluateJavaScript(click(second)) }
        while receiver.messages.isEmpty, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        return try XCTUnwrap(receiver.messages.first, "aucun message pour \(touched)")
    }

    func testNeighbouringMeaningsAreNeverGlued() async throws {
        for (html, touched, expected) in [
            ("<ol class='gloss'><li>plafond</li><li>toit</li></ol>", "plafond", "plafond"),
            ("<ol class='gloss'><li>prix plafond</li><li>plafonnier</li></ol>", "plafond", "plafond"),
            ("<ol class='gloss'><li><span>ceiling</span></li><li>roof</li></ol>", "ceiling", "ceiling"),
            ("<ol class='gloss'><li>天井</li><li>屋根</li></ol>", "天井", "天井"),
            ("<table><tr><td>plafond</td><td>toit</td></tr></table>", "plafond", "plafond"),
            ("<div>plafond<br>toit</div>", "plafond", "plafond"),
            ("<div><span>plafond<br></span>toit</div>", "plafond", "plafond"),
            ("<div class='gloss single'>plafond ; toit</div>", "toit", "toit"),
            ("<div><span class='expr'>wall</span><span class='reading'>ウォール</span></div>", "wall", "wall"),
        ] {
            let text = try await touch(touched, in: html)["text"] as? String
            XCTAssertEqual(text, expected, html)
        }
    }

    /// Le toucher dit de quelle fiche il vient : arrivé après un changement de page, il est ignoré.
    func testBookPageComesWithItsCard() async throws {
        let sent = try await touch("Ouvrir", in: "<div class='w-fr' data-row='4.l-1-0'><a class='act' data-page='2'>Ouvrir la p. 16</a></div>")
        XCTAssertEqual(sent["type"] as? String, "page")
        XCTAssertEqual(sent["row"] as? String, "4.l-1-0")
        XCTAssertEqual(sent["rank"] as? Int, 2)
    }

    /// Le dessin des traits rouvert par un retour sur la fiche ne la fait pas défiler ; ouvert du doigt, il se montre.
    func testOnlyATouchBringsTheDrawingIntoView() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        view.loadHTMLString("<html><body><div style='height:380px'></div><details class='drawing'><summary class='tool'>traits</summary><div style='height:300px'></div></details>"
            + "<div style='height:2000px'></div><script>\(GlossaryRenderer.script)</script></body></html>", baseURL: nil)
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("document.readyState==='complete'&&!!document.querySelector('.drawing')")) as? Bool != true { try await Task.sleep(nanoseconds: 20_000_000) }
        _ = try await view.evaluateJavaScript("document.querySelector('details').open=true;1")
        try await Task.sleep(nanoseconds: 300_000_000)
        let restored = try await view.evaluateJavaScript("scrollY") as? Double
        XCTAssertEqual(restored, 0)
        _ = try await view.evaluateJavaScript("document.querySelector('details').open=false;document.querySelector('summary').click();1")
        var touched = 0.0
        while Date() < end, touched == 0 {
            try await Task.sleep(nanoseconds: 20_000_000)
            touched = try await view.evaluateJavaScript("scrollY") as? Double ?? 0
        }
        XCTAssertGreaterThan(touched, 0)
    }

    /// Traductions du mot : dans leur cadre, un point chacune, retirées quand il n'y en a plus. « Refaire » ouvre le menu ; un mot
    /// français se cherche (recette 1.8.6 (141) : il n'était pas sélectionnable).
    func testTranslationsHaveTheirOwnBoxAndTheirWordsAreLookedUp() async throws {
        let receiver = Receiver(), configuration = WKWebViewConfiguration()
        configuration.userContentController.add(receiver, name: "kyokasho")
        configuration.userContentController.addUserScript(WKUserScript(source: FrenchRow.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        view.loadHTMLString("<html><head><style>\(GlossaryRenderer.baseCSS)</style></head><body><section>天井</section>\(GlossaryRenderer.frenchPlace)"
            + "<script>\(GlossaryRenderer.script)</script></body></html>", baseURL: nil)
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("typeof kyoFR")) as? String != "function" { try await Task.sleep(nanoseconds: 20_000_000) }
        let box = try XCTUnwrap(FrenchRow.box(words: ["plafond"], texts: ["Partie haute d'une pièce."], byHand: false))
        let rows = String(decoding: try JSONEncoder().encode(["3.fr-0-0": box]), as: UTF8.self)
        let place = "(e=>e?e.parentElement.previousElementSibling.tagName+[...e.querySelectorAll('.ai li')].map(p=>p.textContent).join('|'):'rien')(document.querySelector('.w-fr'))"
        let shown = try await view.evaluateJavaScript("kyoFR(\(rows));\(place)") as? String
        XCTAssertEqual(shown, "SECTIONplafond|Partie haute d'une pièce.")
        _ = try await view.evaluateJavaScript("document.querySelector('.w-fr button').click()")
        while receiver.messages.isEmpty, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(receiver.messages.first?["type"] as? String, "translate")
        _ = try await view.evaluateJavaScript("""
            (()=>{const n=document.querySelectorAll('.w-fr li')[1].firstChild,r=document.createRange();r.setStart(n,8);r.setEnd(n,9);
            const b=r.getBoundingClientRect();n.parentElement.dispatchEvent(new MouseEvent('click',{bubbles:true,clientX:b.left+1,clientY:b.top+b.height/2}))})()
            """)
        while receiver.messages.count < 2, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(receiver.messages.last?["type"] as? String, "lookup")
        XCTAssertEqual(receiver.messages.last?["text"] as? String, "haute")
        let after = try await view.evaluateJavaScript("kyoFR({});\(place)") as? String
        XCTAssertEqual(after, "rien")
    }

    /// Recette 1.8.6 (141) : il fallait viser la lettre même. L'interligne, le blanc voisin et la lecture du grand mot comptent ;
    /// un toucher loin de tout texte ne cherche rien.
    func testATouchNextToALetterCounts() async throws {
        let html = "<div class='headword big' style='--n:2'><ruby><a class='k' data-kanji='天'>天</a><rt>てん</rt></ruby><ruby><a class='k' data-kanji='井'>井</a><rt>じょう</rt></ruby></div>"
            + "<p style='line-height:3;margin:0'>天井<br>屋根</p><div class='far'><ruby>窓<rt>まど</rt></ruby></div>"
        for (dx, dy, selector, expected) in [
            (0.9, -0.35, "p", "井"), (0.9, 1.35, "p", "井"), (1.4, 0.5, "p", "井"), (0.5, 0.5, "p", "井"),
            (9.0, 0.5, "p", nil), (0.5, 0.5, "rt", "天"),
            // Loin d'un furigana, puis dessus.
            (12.0, 0.5, ".far rt", nil), (0.5, 0.5, ".far rt", "窓"),
        ] as [(Double, Double, String, String?)] {
            let receiver = Receiver(), configuration = WKWebViewConfiguration()
            configuration.userContentController.add(receiver, name: "kyokasho")
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
            view.loadHTMLString("<html><head><style>\(GlossaryRenderer.baseCSS)</style></head><body>\(html)<script>\(GlossaryRenderer.script)</script></body></html>", baseURL: nil)
            let end = Date().addingTimeInterval(20)
            // Dans le paragraphe : la seconde lettre de la première ligne. Dans la lecture : la première.
            let click = """
                (()=>{if(document.readyState!=='complete')return false;const n=document.querySelector('\(selector)').firstChild,i=\(selector == "p" ? 1 : 0);
                const r=document.createRange();r.setStart(n,i);r.setEnd(n,i+1);const b=r.getBoundingClientRect(),x=b.left+b.width*\(dx),y=b.top+b.height*\(dy);
                (document.elementFromPoint(x,y)||document.body).dispatchEvent(new MouseEvent('click',{bubbles:true,clientX:x,clientY:y}));return true})()
                """
            while Date() < end, (try? await view.evaluateJavaScript(click)) as? Bool != true { try await Task.sleep(nanoseconds: 20_000_000) }
            try await Task.sleep(nanoseconds: 150_000_000)
            let message = receiver.messages.first
            XCTAssertEqual((message?["text"] ?? message?["character"]) as? String, expected, "\(selector) \(dx) \(dy)")
        }
    }

    /// Onglet « Exemples » : chaque phrase a son bouton, qui dit laquelle traduire ; la traduction remplace « Pas de traduction ».
    func testAnExampleAsksForItsOwnTranslation() async throws {
        let receiver = Receiver(), configuration = WKWebViewConfiguration()
        configuration.userContentController.add(receiver, name: "kyokasho")
        configuration.userContentController.addUserScript(WKUserScript(source: FrenchRow.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        view.loadHTMLString(GlossaryRenderer().page(examples: [.book("壁を塗る。", source: "p. 1"), .book("床を張る。", source: "p. 2")], dictionaries: []), baseURL: nil)
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("typeof kyoFR")) as? String != "function" { try await Task.sleep(nanoseconds: 20_000_000) }
        func show(_ state: FrenchText?) async throws -> String? {
            let rows = String(decoding: try JSONEncoder().encode(["7.e-0-0": FrenchRow.example(nil), "7.e-1-0": FrenchRow.example(state)]), as: UTF8.self)
            return try await view.evaluateJavaScript("kyoFR(\(rows));[...document.querySelectorAll('.none')].map(e=>getComputedStyle(e).display).join()") as? String
        }
        let before = try await show(nil)
        XCTAssertEqual(before, "inline,inline")
        _ = try await view.evaluateJavaScript("document.querySelectorAll('.w-fr button')[1].click()")
        while receiver.messages.isEmpty, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(receiver.messages.last?["row"] as? String, "7.e-1-0")
        let after = try await show(.done("On pose le <sol>.", note: "raison"))
        XCTAssertEqual(after, "inline,none")
        let text = try await view.evaluateJavaScript("document.querySelector('.w-fr p').textContent") as? String
        XCTAssertEqual(text, "On pose le <sol>.")
    }

    /// Rubrique dépliée, page quittée puis rouverte : elle l'est encore, et les autres restent comme elles étaient.
    func testAnOpenedSectionIsOpenAgainOnReturn() async throws {
        let receiver = Receiver(), configuration = WKWebViewConfiguration()
        configuration.userContentController.add(receiver, name: "kyokasho")
        configuration.userContentController.addUserScript(WKUserScript(source: PageScroll.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        let html = "<html><body><details><summary>A</summary>a</details><details><summary>B</summary>b</details></body></html>"
        let state = "document.readyState==='complete'?[...document.querySelectorAll('details')].map(d=>d.open).join():''"
        let end = Date().addingTimeInterval(20)
        func loaded() async throws {
            while Date() < end, (try? await view.evaluateJavaScript(state)) as? String != "false,false" { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        view.loadHTMLString(html, baseURL: nil)
        try await loaded()
        _ = try await view.evaluateJavaScript("document.querySelectorAll('details')[1].open=true;0")
        while receiver.messages.isEmpty, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        let ranks = try XCTUnwrap(receiver.messages.last?["ranks"] as? [Int])
        XCTAssertEqual(ranks, [1])
        var scroll = PageScroll()
        scroll.show(1, leavingAt: 0)
        scroll.note(opened: ranks)
        scroll.show(2, leavingAt: 0)
        scroll.show(1, leavingAt: 0)
        view.loadHTMLString(html, baseURL: nil)
        try await loaded()
        _ = try await view.evaluateJavaScript(try XCTUnwrap(scroll.loaded()) + ";0")
        let shown = try await view.evaluateJavaScript(state) as? String
        XCTAssertEqual(shown, "false,true")
    }

    /// Écouter et Carte du premier mot sont dans l'en-tête de la fiche ; les autres résultats gardent les leurs.
    func testOnlyTheFirstResultLosesItsButtons() async throws {
        let term = TermResult(expression: "天井", reading: "てんじょう", matchedText: "天井", inflectionRules: [], definitions: [],
                              frequencies: [], pitches: [], ipa: [])
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        view.loadHTMLString(GlossaryRenderer().page(terms: [term, term], dictionaries: []), baseURL: nil)
        let displays = "[...document.querySelectorAll('.actions')].map(e=>getComputedStyle(e).display).join()"
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("document.readyState==='complete'&&document.querySelectorAll('.actions').length===2")) as? Bool != true {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let shown = try await view.evaluateJavaScript(displays) as? String
        XCTAssertEqual(shown, "none,flex")
    }

    /// Style de Jitendex : une règle qui en contient une autre n'avale pas les suivantes, et reste limitée à son dictionnaire.
    func testNestedDictionaryRulesDoNotSwallowTheNext() async throws {
        let css = GlossaryRenderer.scopeCSS("ul{color:red;& li{margin:1px}}@media print{p{color:red}}p{margin-left:7px}", dictionary: "D")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        view.loadHTMLString("<html><head><style>\(css)</style></head><body><p>a</p><div data-dictionary='D'><p>b</p></div></body></html>", baseURL: nil)
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("document.readyState==='complete'&&document.querySelectorAll('p').length===2")) as? Bool != true {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let margins = try await view.evaluateJavaScript("[...document.querySelectorAll('p')].map(e=>getComputedStyle(e).marginLeft).join()") as? String
        XCTAssertEqual(margins, "0px,7px")
    }

    /// Un composé écrit en plusieurs morceaux dans le même bloc reste entier.
    func testCompoundsStayWhole() async throws {
        for (html, touched, expected) in [
            ("<p><ruby>天<rt>てん</rt></ruby><ruby>井<rt>じょう</rt></ruby>の高さ</p>", "天", "天井の高さ"),
            ("<p><b>天</b>井の高さ</p>", "天", "天井の高さ"),
            ("<p>USB端子</p>", "USB", "USB端子"), ("<p>A4判</p>", "A4", "A4判"), ("<p>Tシャツ</p>", "T", "Tシャツ"),
        ] {
            let text = try await touch(touched, in: html)["text"] as? String
            XCTAssertEqual(text, expected, html)
        }
    }

    /// Un furigana touché vaut le mot qu'il surmonte ; celui du titre, dont la fiche est déjà ouverte, ne fait rien.
    func testReadingOpensTheWordUnderIt() async throws {
        for (html, touched, expected) in [
            ("<p>この<ruby>天井<rt>てんじょう</rt></ruby>の高さ</p>", "じ", "天井の高さ"),
            ("<p><ruby>天<rt>てん</rt></ruby><ruby>井<rt>じょう</rt></ruby>の高さ</p>", "て", "天井の高さ"),
            ("<p><ruby>高<rp>(</rp><rt>たか</rt><rp>)</rp>台<rp>(</rp><rt>だい</rt><rp>)</rp></ruby>に</p>", "だ", "台に"),
            ("<div class='headword'><ruby>天井<rt>てん</rt></ruby></div><p>屋根</p>", "て", nil),
        ] as [(String, String, String?)] {
            // Second toucher, sur un texte ordinaire : il prouve que le premier n'a rien envoyé.
            let text = try await touch(touched, then: expected == nil ? "屋" : nil, in: html)["text"] as? String
            XCTAssertEqual(text, expected ?? "屋根", html)
        }
    }

    /// ✓ attend la vraie carte : au toucher, le bouton garde son ＋ et ne prend pas un second toucher.
    func testCardButtonDoesNotClaimTheCardExists() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        view.loadHTMLString("<html><body><button class='btn card' data-index='0'>＋</button><script>\(GlossaryRenderer.script)</script></body></html>", baseURL: nil)
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("document.readyState==='complete'&&!!document.querySelector('.btn')")) as? Bool != true {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let shown = try await view.evaluateJavaScript("(b=>{b.click();return b.textContent+b.disabled})(document.querySelector('.btn'))") as? String
        XCTAssertEqual(shown, "＋true")
    }

    func testKanjiLinkOpensTheKanji() async throws {
        let message = try await touch("井", in: "<div><ruby><a class='k' data-kanji='天'>天</a><a class='k' data-kanji='井'>井</a><rt>てんじょう</rt></ruby></div>")
        XCTAssertEqual(message["type"] as? String, "kanji")
    }
}
#endif

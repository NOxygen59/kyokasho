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

    private func touch(_ touched: String, in html: String) async throws -> [String: Any] {
        let receiver = Receiver(), configuration = WKWebViewConfiguration()
        configuration.userContentController.add(receiver, name: "kyokasho")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        view.loadHTMLString("<html><head><style>\(GlossaryRenderer.baseCSS)</style></head><body>\(html)<script>\(GlossaryRenderer.script)</script></body></html>",
                            baseURL: nil)
        let click = """
        (()=>{if(document.readyState!=='complete')return false;
        const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);let n;
        while(n=w.nextNode()){const i=n.textContent.indexOf('\(touched)');if(i<0||n.parentElement.tagName==='SCRIPT')continue;
        const r=document.createRange();r.setStart(n,i);r.setEnd(n,i+1);const b=r.getBoundingClientRect(),x=b.left+b.width*.4,y=b.top+b.height/2;
        document.elementFromPoint(x,y).dispatchEvent(new MouseEvent('click',{bubbles:true,clientX:x,clientY:y}));return true}return false})()
        """
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            if (try? await view.evaluateJavaScript(click)) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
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

    /// L'infobulle du bouton suit la carte : ajoutée, reposée sans changement, puis retirée.
    func testCardButtonTitleFollowsTheCard() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        view.loadHTMLString("<html><body><button class='btn card' data-index='0' title='Créer' data-other='Déjà'>＋</button><script>\(FrenchRow.script)</script></body></html>", baseURL: nil)
        let end = Date().addingTimeInterval(20)
        while Date() < end, (try? await view.evaluateJavaScript("typeof kyoFR")) as? String != "function" { try await Task.sleep(nanoseconds: 20_000_000) }
        for (carded, expected) in [("[0]", "Déjà✓"), ("[0]", "Déjà✓"), ("[]", "Créer＋"), ("[]", "Créer＋")] {
            let shown = try await view.evaluateJavaScript("kyoFR({},null,\(carded));(b=>b.title+b.textContent)(document.querySelector('.btn'))") as? String
            XCTAssertEqual(shown, expected)
        }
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

    func testKanjiLinkOpensTheKanji() async throws {
        let message = try await touch("井", in: "<div><ruby><a class='k' data-kanji='天'>天</a><a class='k' data-kanji='井'>井</a><rt>てんじょう</rt></ruby></div>")
        XCTAssertEqual(message["type"] as? String, "kanji")
    }
}
#endif

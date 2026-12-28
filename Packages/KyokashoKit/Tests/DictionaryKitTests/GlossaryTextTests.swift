// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DictionaryKit
import XCTest

final class GlossaryTextTests: XCTestCase {
    func testPlainStrings() {
        XCTAssertEqual(GlossaryText.plain(#"["to eat","to live on"]"#), "to eat ; to live on")
    }

    func testStructuredContentSkipsRubyAndImages() {
        let json = #"[{"type":"structured-content","content":[{"tag":"ruby","content":["食",{"tag":"rt","content":"た"}]},"べる",{"tag":"img","path":"a.png"},{"tag":"ul","content":[{"tag":"li","content":"manger"},{"tag":"li","content":"vivre de"}]}]}]"#
        XCTAssertEqual(GlossaryText.plain(json), "食べる manger vivre de")
    }

    /// Liens vers la source et code interne ne sont pas des sens.
    func testLinksAndRedirections() {
        let json = #"[{"type":"structured-content","content":[{"tag":"ol","data":{"content":"glosses"},"content":[{"tag":"li","content":"親しい友人。"}]},{"tag":"div","data":{"content":"backlink"},"content":[{"tag":"a","content":"Wiktionary"}," | ",{"tag":"a","content":"Kaikki"}]}]}]"#
        XCTAssertEqual(GlossaryText.items(json), ["親しい友人。"])
        XCTAssertEqual(GlossaryText.items(json, links: true), ["親しい友人。 Wiktionary | Kaikki"], "la clé d'un mot gardé ne change pas")
        XCTAssertEqual(GlossaryText.items(#"[["親交",["transliteration"]]]"#), ["→ 親交"])
        XCTAssertEqual(GlossaryText.plain(#"[["lire",["past participle"]],["lire",["redirected from lu"]]]"#), "→ lire")
    }

    func testLimit() {
        XCTAssertEqual(GlossaryText.plain(#"["abcdefghij"]"#, limit: 5), "abcd…")
    }

    func testInvalid() {
        XCTAssertEqual(GlossaryText.plain("pas du json"), "")
    }
}

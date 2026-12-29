// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Furigana ajoutés aux exemples que le dictionnaire livre sans lecture.
final class ExampleReadingsTests: XCTestCase {
    private func html(_ sentence: String, furigana: Bool = true, kind: String = "example-sentence-a") -> String {
        var renderer = GlossaryRenderer()
        renderer.options.showFurigana = furigana
        renderer.rubies = { text in
            [("家", "いえ"), ("郵便局", "ゆうびんきょく"), ("行", "い")].compactMap { word, reading in
                let range = (text as NSString).range(of: word)
                return range.location == NSNotFound ? nil : (range, reading)
            }.sorted { $0.range.location < $1.range.location }
        }
        return renderer.glossaryHTML(#"[{"type":"structured-content","content":{"tag":"div","data":{"content":"\#(kind)"},"content":\#(sentence)}}]"#, dictionaryId: 1)
    }

    private func ruby(_ text: String, _ reading: String) -> String {
        "<ruby class=\"gloss-sc-ruby\">\(text)<rt class=\"gloss-sc-rt\">\(reading)</rt></ruby>"
    }

    func testReadingsFollowTheColouredWord() {
        // 𠮷 compte deux unités UTF-16 : les zones suivantes restent justes.
        let shown = html(#"{"tag":"span","content":["𠮷さんの",{"tag":"span","content":"家"},"から郵便局へ行く。"]}"#)
        XCTAssertTrue(shown.contains("𠮷さんの<span class=\"gloss-sc-span\">\(ruby("家", "いえ"))</span>から\(ruby("郵便局", "ゆうびんきょく"))へ\(ruby("行", "い"))く。"), shown)
    }

    func testAReadingAcrossTwoPiecesIsLeftOut() {
        let shown = html(#"["郵便",{"tag":"span","content":"局"},"へ行く"]"#)
        XCTAssertTrue(shown.contains("郵便<span class=\"gloss-sc-span\">局</span>へ\(ruby("行", "い"))く"), shown)
    }

    func testDictionaryReadingsTranslationAndSettingAreRespected() {
        let provided = html(#"[{"tag":"ruby","content":["家",{"tag":"rt","content":"うち"}]},"へ行く"]"#)
        XCTAssertTrue(provided.contains(ruby("家", "うち") + "へ行く"), provided)
        XCTAssertFalse(html(#""家へ行く""#, furigana: false).contains("<ruby"))
        XCTAssertFalse(html(#""家へ行く""#, kind: "example-sentence-b").contains("<ruby"))
    }
}

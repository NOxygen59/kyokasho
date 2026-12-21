// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59
#if os(macOS)
import Foundation
import OCRKit
import XCTest
@testable import GLMOCRKit

final class LocalWordTests: XCTestCase {
    func testSingleFrenchWord() {
        XCTAssertEqual(JapaneseHeadword.singleWord("« Plafond »"), "plafond")
        XCTAssertNil(JapaneseHeadword.singleWord("un plafond"))
        XCTAssertNil(JapaneseHeadword.singleWord("天井"))
        XCTAssertNil(JapaneseHeadword("ceiling", reading: ""))
    }

    func testInstalledWordTranslator() async throws {
        guard let root = ProcessInfo.processInfo.environment["KYOKASHO_MODELS"] else { throw XCTSkip("Modèles locaux requis") }
        let translator = PageTranslator(store: ModelStore(root: URL(fileURLWithPath: root)), model: .hymt3)
        var answers: [String:String] = [:]
        for (text, reading) in [("天井","てんじょう"), ("天井高","てんじょうだか"), ("食べる","たべる"), ("窓","まど"), ("照明","しょうめい")] {
            let word = try XCTUnwrap(JapaneseHeadword(text, reading: reading))
            let result = try await translator.frenchWord(word)
            print("TEST-JA-FR", text, result ?? "—")
            answers[text] = result
        }
        await translator.unload()
        XCTAssertEqual(answers["天井"], "plafond")
        XCTAssertEqual(answers["窓"], "fenêtre")
        XCTAssertEqual(answers["食べる"], "manger")
    }
}
#endif

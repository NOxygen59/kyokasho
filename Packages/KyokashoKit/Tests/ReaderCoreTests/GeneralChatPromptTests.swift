// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

/// v140 : un chat général repart des messages affichés, sans rien d'un livre.
final class GeneralChatPromptTests: XCTestCase {
    func testInstructionsNeverSpeakOfPassages() {
        XCTAssertFalse(GeneralChatPrompt.instructions.contains("extrait"))
        XCTAssertFalse(GeneralChatPrompt.instructions.contains("[p."))
    }

    func testContextKeepsRealAnswersWithoutTheirThinking() throws {
        XCTAssertNil(GeneralChatPrompt.context([]))
        let noAnswer = ChatThinking.appMark + "(pas de réponse)"
        XCTAssertNil(GeneralChatPrompt.context([(true, "arrêtée"), (false, noAnswer)]))
        let text = try XCTUnwrap(GeneralChatPrompt.context([
            (true, "un"), (false, ChatThinking.start + "secret" + ChatThinking.close + "réponse un"),
            (true, "arrêtée"), (false, noAnswer),
            (true, "deux"), (false, "réponse deux")]))
        XCTAssertTrue(text.contains("Utilisateur : un\nAssistant : réponse un\nUtilisateur : deux\nAssistant : réponse deux\n"))
        XCTAssertFalse(text.contains("secret"))
        XCTAssertFalse(text.contains("arrêtée"))
    }

    func testContextKeepsTheLastWholeExchangesUnderTheBudget() throws {
        let turns = (1...4).flatMap { [(fromUser: true, text: "q\($0)"), (fromUser: false, text: String(repeating: "\($0)", count: 60))] }
        let text = try XCTUnwrap(GeneralChatPrompt.context(turns, budget: 200))
        XCTAssertFalse(text.contains("q2"))
        XCTAssertTrue(text.contains("q3"))
        XCTAssertTrue(text.contains("q4"))
        // Un seul échange trop long : raccourci, pas oublié.
        let long = try XCTUnwrap(GeneralChatPrompt.context([(true, String(repeating: "x", count: 900)), (false, "corrigé")], budget: 200))
        XCTAssertTrue(long.contains(String(repeating: "x", count: 100) + "\nAssistant : corrigé"))
        XCTAssertFalse(long.contains(String(repeating: "x", count: 101)))
    }
}

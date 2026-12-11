// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import ReaderCore
import XCTest

/// P-24 : réflexion séparée de la réponse.
final class ChatThinkingTests: XCTestCase {
    func testThinkingThenAnswer() {
        let parts = ChatThinking.split("Je compte les pages.\n</think>\n\nIl y a 3 pages.", thinkingStarted: true)
        XCTAssertEqual(parts, .init(thinking: "Je compte les pages.", answer: "Il y a 3 pages.", thinkingDone: true))
    }

    func testThinkingStillBeingWritten() {
        let parts = ChatThinking.split("Je regarde la p. 53", thinkingStarted: true)
        XCTAssertEqual(parts, .init(thinking: "Je regarde la p. 53", answer: "", thinkingDone: false))
    }

    func testExplicitOpeningTag() {
        let parts = ChatThinking.split("<think>Hmm</think>Oui.", thinkingStarted: false)
        XCTAssertEqual(parts, .init(thinking: "Hmm", answer: "Oui.", thinkingDone: true))
    }

    func testPlainAnswerWithoutThinking() {
        let text = "Réponse normale, sans balise."
        XCTAssertEqual(ChatThinking.split(text, thinkingStarted: false), .init(thinking: nil, answer: text, thinkingDone: true))
    }

    func testEmptyThinkingIsHidden() {
        let parts = ChatThinking.split("\n\n</think>\n\nBonjour", thinkingStarted: true)
        XCTAssertEqual(parts, .init(thinking: nil, answer: "Bonjour", thinkingDone: true))
    }

    func testTagInsideTheAnswerIsNotAnOpening() {
        let text = "Le mot <think> apparaît ici."
        XCTAssertEqual(ChatThinking.split(text, thinkingStarted: false).answer, text)
    }
}

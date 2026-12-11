// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import ReaderCore
import XCTest

/// P-24 : réflexion séparée de la réponse ; chaque message porte ses balises (revue Codex du passage 1).
final class ChatThinkingTests: XCTestCase {
    func testThinkingThenAnswer() {
        let parts = ChatThinking.split("<think>Je compte les pages.\n</think>\n\nIl y a 3 pages.")
        XCTAssertEqual(parts, .init(thinking: "Je compte les pages.", answer: "Il y a 3 pages.", thinkingDone: true))
    }

    func testThinkingStillBeingWritten() {
        XCTAssertEqual(ChatThinking.split("<think>Je regarde la p. 53"),
                       .init(thinking: "Je regarde la p. 53", answer: "", thinkingDone: false))
    }

    func testInterruptedThinkingIsClosedNotTurnedIntoAnAnswer() {
        let stopped = ChatThinking.closed("<think>Je regarde la p. 53")
        XCTAssertEqual(ChatThinking.split(stopped), .init(thinking: "Je regarde la p. 53", answer: "", thinkingDone: true))
        // Notes de l'app ajoutées ensuite : du côté de la réponse.
        XCTAssertEqual(ChatThinking.split(stopped + "\n\nAvis").answer, "Avis")
        XCTAssertEqual(ChatThinking.closed(stopped), stopped)
    }

    func testPlainAnswerEvenWithLiteralClosingTag() {
        for text in ["Réponse normale.", "La balise `</think>` clôt le bloc.", "Le mot <think> apparaît ici."] {
            XCTAssertEqual(ChatThinking.split(text), .init(thinking: nil, answer: text, thinkingDone: true))
            XCTAssertEqual(ChatThinking.closed(text), text)
        }
    }

    func testEmptyThinkingIsHidden() {
        XCTAssertEqual(ChatThinking.split("<think>\n\n</think>\n\nBonjour"), .init(thinking: nil, answer: "Bonjour", thinkingDone: true))
    }

    func testRepeatedOpeningTagFromTheModel() {
        XCTAssertEqual(ChatThinking.split("<think><think>\nHmm</think>Oui."), .init(thinking: "Hmm", answer: "Oui.", thinkingDone: true))
    }

    func testNoAnswerGoesBeforeTheAppNotices() {
        let text = ChatThinking.prefixingAnswer("<think>Hmm</think>\n\nAvis", with: "(pas de réponse)")
        XCTAssertEqual(ChatThinking.split(text), .init(thinking: "Hmm", answer: "(pas de réponse)\n\nAvis", thinkingDone: true))
        XCTAssertEqual(ChatThinking.prefixingAnswer("Avis", with: "(pas de réponse)"), "(pas de réponse)\n\nAvis")
        XCTAssertEqual(ChatThinking.prefixingAnswer("", with: "(pas de réponse)"), "(pas de réponse)")
    }

    func testClosingTagArrivingInPieces() {
        var text = ChatThinking.open
        for chunk in ["Hmm", "</th", "ink>", "Oui."] { text += chunk }
        XCTAssertEqual(ChatThinking.split(text).answer, "Oui.")
    }
}

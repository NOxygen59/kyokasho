// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import ReaderCore
import XCTest

/// P-24 : réflexion séparée de la réponse ; chaque message porte ses balises (revue Codex du passage 1).
final class ChatThinkingTests: XCTestCase {
    func testGemmaChannel() {
        let text = ChatThinking.start + ["<|channel>", "thought", "\nJe cherche.", "<channel|>", "Réponse."].map(ChatThinking.unified).joined()
        XCTAssertEqual(ChatThinking.split(text), .init(thinking: "Je cherche.", answer: "Réponse.", thinkingDone: true))
    }

    func testThinkingThenAnswer() {
        let parts = ChatThinking.split(ChatThinking.start + "Je compte les pages.\n</think>\n\nIl y a 3 pages.")
        XCTAssertEqual(parts, .init(thinking: "Je compte les pages.", answer: "Il y a 3 pages.", thinkingDone: true))
    }

    func testThinkingStillBeingWritten() {
        XCTAssertEqual(ChatThinking.split(ChatThinking.start + "Je regarde la p. 53"),
                       .init(thinking: "Je regarde la p. 53", answer: "", thinkingDone: false))
    }

    func testInterruptedThinkingIsClosedNotTurnedIntoAnAnswer() {
        let stopped = ChatThinking.closed(ChatThinking.start + "Je regarde la p. 53")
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
        XCTAssertEqual(ChatThinking.split(ChatThinking.start + "\n\n</think>\n\nBonjour"), .init(thinking: nil, answer: "Bonjour", thinkingDone: true))
    }

    func testRepeatedOpeningTagFromTheModel() {
        XCTAssertEqual(ChatThinking.split(ChatThinking.start + "<think>\nHmm</think>Oui."), .init(thinking: "Hmm", answer: "Oui.", thinkingDone: true))
    }

    func testNoAnswerGoesBeforeTheAppNotices() {
        let text = ChatThinking.prefixingAnswer(ChatThinking.start + "Hmm</think>\n\nAvis", with: "(pas de réponse)")
        XCTAssertEqual(ChatThinking.split(text), .init(thinking: "Hmm", answer: "(pas de réponse)\n\nAvis", thinkingDone: true))
        XCTAssertEqual(ChatThinking.prefixingAnswer("Avis", with: "(pas de réponse)"), "(pas de réponse)\n\nAvis")
        XCTAssertEqual(ChatThinking.prefixingAnswer("", with: "(pas de réponse)"), "(pas de réponse)")
    }

    func testAnswerIndentationIsKept() {
        // Relecture finale Codex B1 : seuls les sauts de ligne après `</think>` sont ôtés, pas le retrait d'un bloc de code.
        XCTAssertEqual(ChatThinking.split(ChatThinking.start + "Hmm</think>\n\n    let x = 1").answer, "    let x = 1")
    }

    func testModelWrittenTagIsAnOrdinaryAnswer() {
        // Relecture finale Codex B1 : sans la marque de l'app, `<think>` en tête vient du modèle.
        let text = "<think>Exemple</think>"
        XCTAssertEqual(ChatThinking.split(text), .init(thinking: nil, answer: text, thinkingDone: true))
        XCTAssertEqual(ChatThinking.closed("<think>ouvert"), "<think>ouvert")
    }

    func testClosingTagArrivingInPieces() {
        var text = ChatThinking.start
        for chunk in ["Hmm", "</th", "ink>", "Oui."] { text += chunk }
        XCTAssertEqual(ChatThinking.split(text).answer, "Oui.")
    }
}

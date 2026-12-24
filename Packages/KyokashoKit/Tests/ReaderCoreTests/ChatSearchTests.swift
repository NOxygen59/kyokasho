// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import XCTest

final class ChatSearchTests: XCTestCase {
    func testTitleThenMessagesWithoutCaseOrAccents() {
        XCTAssertEqual(ChatSearch.excerpt(of: " ecole ", title: "Mon École", messages: []), "")
        XCTAssertEqual(ChatSearch.excerpt(of: "天井", title: "Kanji", messages: ["Bonjour", "Le mot\n天井 veut dire plafond"]),
                       "Le mot 天井 veut dire plafond")
        XCTAssertNil(ChatSearch.excerpt(of: "bois", title: "Kanji", messages: ["Bonjour"]))
        XCTAssertEqual(ChatSearch.excerpt(of: "  ", title: "Kanji", messages: []), "", "champ vide : tout reste")
    }

    func testLongMessageIsCutAroundTheWord() {
        let text = String(repeating: "a", count: 100) + "bois" + String(repeating: "c", count: 100)
        XCTAssertEqual(ChatSearch.excerpt(of: "bois", title: "", messages: [text]),
                       "…" + String(repeating: "a", count: 30) + "bois" + String(repeating: "c", count: 60) + "…")
    }

    func testHiddenThinkingIsNotSearched() {
        let message = ChatThinking.start + "je pense au bois" + ChatThinking.close + "\n\nVoici la forêt"
        XCTAssertNil(ChatSearch.excerpt(of: "bois", title: "", messages: [message]))
        XCTAssertEqual(ChatSearch.excerpt(of: "forêt", title: "", messages: [message]), "Voici la forêt")
    }
}

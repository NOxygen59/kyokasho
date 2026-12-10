// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

/// PLAN-CHAT-LIVRE-001, avenant AV-CHAT-01 : export d'une conversation.
final class ChatExportTests: XCTestCase {
    func testMarkdownKeepsEveryTurnVerbatim() {
        let turns = [ChatExport.Turn(fromUser: true, text: "Sur la page 25, l'ALC ?"),
                     ChatExport.Turn(fromUser: false, text: "Béton cellulaire [p. 25].\n\nPages consultées : p. 25"),
                     ChatExport.Turn(fromUser: false, text: "  ")]
        let text = ChatExport.markdown(title: "ALC", document: "Manuel", date: Date(timeIntervalSince1970: 0), turns: turns)
        XCTAssertTrue(text.hasPrefix("# ALC\n\nDocument : Manuel  \nExporté le "))
        XCTAssertTrue(text.contains("## Question\n\nSur la page 25, l'ALC ?\n"))
        XCTAssertTrue(text.contains("## Réponse\n\nBéton cellulaire [p. 25].\n\nPages consultées : p. 25\n"))
        XCTAssertEqual(text.components(separatedBy: "## Réponse").count - 1, 1, "message vide exporté")
    }

    func testWithoutDocument() {
        let text = ChatExport.markdown(title: "Libre", document: nil, date: Date(), turns: [])
        XCTAssertFalse(text.contains("Document :"))
    }

    func testFileNameIsSafe() {
        XCTAssertEqual(ChatExport.fileName(title: "a/b:c"), "Chat - a-b-c.md")
        XCTAssertEqual(ChatExport.fileName(title: "  "), "Chat - conversation.md")
        XCTAssertEqual(ChatExport.fileName(title: String(repeating: "x", count: 100)).count, "Chat - .md".count + 60)
    }
}

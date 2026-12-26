// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import OCRKit
import XCTest

final class TextTranslationTests: XCTestCase {
    private func joined(_ pieces: [TextTranslation.Piece]) -> String { pieces.map { $0.text + $0.after }.joined() }

    func testPiecesLoseNothingAndCutAtTheRightPlace() {
        let sentence = "Le mur mesure 3.5 mètres. "
        for text in ["", "Bonjour.", "  \n", String(repeating: sentence, count: 60), String(repeating: "天井板を固定する。", count: 120),
                     String(repeating: "あ", count: 1_300), "Un.\n\n" + String(repeating: "mot ", count: 300)] {
            let pieces = TextTranslation.pieces(text)
            XCTAssertEqual(joined(pieces), text)
            XCTAssertTrue(pieces.allSatisfy { $0.text.count <= TextTranslation.batch })
        }
        // « 3.5 » n'est pas une fin de phrase.
        XCTAssertTrue(TextTranslation.pieces(String(repeating: sentence, count: 60)).allSatisfy { $0.text.hasSuffix("mètres.") })
        XCTAssertTrue(TextTranslation.pieces(String(repeating: "天井板を固定する。", count: 120)).allSatisfy { $0.text.hasSuffix("。") })
    }

    func testKeepsLineBreaksBetweenPiecesAndReportsProgress() async throws {
        let first = String(repeating: "a", count: 450), second = String(repeating: "b", count: 450)
        var seen: [String] = []
        let out = try await TextTranslation.translate(first + "\n\n" + second, ask: { " " + $0.prefix(1).uppercased() + "\n" }, progress: { seen.append($0) })
        XCTAssertEqual(out, "A\n\nB")
        XCTAssertEqual(seen, ["A", "A\n\nB"])
    }

    /// Revue Codex : l'espace après « ! » partait avec le morceau suivant et disparaissait ; après « 。 », il n'y en a pas.
    func testSentencesStaySeparatedAcrossPieces() async throws {
        for text in [String(repeating: "Hello there! ", count: 60), String(repeating: "天井板を固定する。", count: 120)] {
            let out = try await TextTranslation.translate(text, ask: { _ in "Fini." }, progress: { _ in })
            XCTAssertEqual(out, Array(repeating: "Fini.", count: TextTranslation.pieces(text).count).joined(separator: " "))
        }
    }

    /// Une réponse coupée ne donne pas une traduction à trous.
    func testOneMissingPieceGivesNothing() async throws {
        let text = String(repeating: "a", count: 450) + "\n" + String(repeating: "b", count: 450)
        let cut = try await TextTranslation.translate(text, ask: { $0.hasPrefix("a") ? "A" : nil }, progress: { _ in })
        let empty = try await TextTranslation.translate(text, ask: { _ in " \n" }, progress: { _ in })
        XCTAssertNil(cut)
        XCTAssertNil(empty)
    }

    /// Un long texte passe entier, morceau par morceau ; s'il s'arrête, le début a déjà été rendu.
    func testLongTextGoesThroughAndKeepsItsBeginning() async throws {
        let text = String(repeating: String(repeating: "a", count: 99) + "\n", count: 100)
        XCTAssertEqual(text.count, TextTranslation.maxLength)
        let whole = try await TextTranslation.translate(text, ask: { $0 }, progress: { _ in })
        XCTAssertEqual(whole?.filter { $0 == "a" }.count, 9_900)
        var asked = 0, shown = ""
        let cut = try await TextTranslation.translate(text, ask: { asked += 1; return asked < 5 ? $0 : nil }, progress: { shown = $0 })
        XCTAssertNil(cut)
        XCTAssertEqual(shown.filter { $0 == "a" }.count, 4 * 5 * 99)
    }

    func testLanguagesDependOnTheModel() throws {
        XCTAssertEqual(Set(SpokenLanguage.all.map(\.id)).count, SpokenLanguage.all.count)
        for model in ["hymt3", "qwen35chat4b"] {
            let spoken = SpokenLanguage.spoken(by: model)
            XCTAssertTrue(spoken.contains { $0.id == "fr" } && spoken.contains { $0.id == "ja" })
            let levels = spoken.compactMap { $0.level(model) }
            XCTAssertEqual(levels, levels.sorted(by: >))
            XCTAssertTrue(levels.allSatisfy { (0...100).contains($0) })
        }
        // Le finnois de Qwen est trop faible pour être proposé.
        let finnish = try XCTUnwrap(SpokenLanguage.find("fi"))
        XCTAssertNil(finnish.level("qwen35chat4b"))
        XCTAssertNotNil(finnish.level("hymt3"))
        XCTAssertFalse(SpokenLanguage.spoken(by: "qwen35chat4b").contains(finnish))
    }

    /// Nommer la langue de départ à Hy-MT3 lui faisait recopier le texte français (26/12/2026).
    func testOfficialPromptNeverNamesTheSourceLanguage() throws {
        let french = try XCTUnwrap(SpokenLanguage.find("fr")), english = try XCTUnwrap(SpokenLanguage.find("en"))
        let official = TextTranslation.prompt("Bonjour", from: french, into: english, official: true)
        XCTAssertFalse(official.contains("French"))
        XCTAssertTrue(official.contains("into English") && official.hasSuffix("\n\nBonjour"))
        XCTAssertTrue(TextTranslation.prompt("Bonjour", from: french, into: english, official: false).contains("French text into English"))
    }
}

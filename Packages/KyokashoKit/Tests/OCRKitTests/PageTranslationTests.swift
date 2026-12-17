// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import OCRKit
import XCTest

final class PageTranslationTests: XCTestCase {
    private let page = "# 天井\n\n<table><tr><td>600</td><td>窓</td></tr></table>\n- 壁\n<img src=\"images/bbox_1_2_3_4.jpg\" />"

    func testSplitLosesNothing() {
        XCTAssertEqual(PageTranslation.split(page).map(\.text).joined(), page)
        XCTAssertEqual(PageTranslation.split(page).filter { !$0.isLayout }.map(\.text), ["天井", "600", "窓", "壁"])
    }

    func testLayoutNeverReachesTheModel() async throws {
        var asked: [String] = []
        let out = try await PageTranslation.translate(page) { text, numbered in
            asked.append(text)
            XCTAssertTrue(numbered)
            return "[1] Plafond\n[2] Fenêtre\n[3] Mur"
        }
        XCTAssertEqual(asked, ["[1] 天井\n[2] 窓\n[3] 壁"])
        XCTAssertEqual(out, .init(text: "# Plafond\n\n<table><tr><td>600</td><td>Fenêtre</td></tr></table>\n- Mur\n<img src=\"images/bbox_1_2_3_4.jpg\" />", untranslated: 0))
    }

    /// Numéros perdus : chaque ligne est refaite seule, rien n'est décalé.
    func testLostNumbersAreRedoneLineByLine() async throws {
        let words = ["天井": "Plafond", "壁": "Mur"]
        let out = try await PageTranslation.translate("天井\n壁") { text, numbered in numbered ? "[1] Plafond" : words[text] }
        XCTAssertEqual(out, .init(text: "Plafond\nMur", untranslated: 0))
        XCTAssertNil(PageTranslation.parse("[1] a\n[1] b", count: 2))
        XCTAssertNil(PageTranslation.parse("[1] a\n[2] b\n[3] c", count: 2))
        XCTAssertEqual(PageTranslation.parse("[1] a\nsuite\n[2] b", count: 2), ["a suite", "b"])
    }

    /// Seule la ligne au nombre perdu est refaite, et gardée si elle est meilleure.
    func testOnlyTheFaultyLineIsRedone() async throws {
        var asked: [String] = []
        let out = try await PageTranslation.translate("幅６００mm\n壁") { text, numbered in
            asked.append(text)
            return numbered ? "[1] Largeur\n[2] Mur" : "Largeur 600 mm"
        }
        XCTAssertEqual(asked, ["[1] 幅６００mm\n[2] 壁", "幅６００mm"])
        XCTAssertEqual(out.text, "Largeur 600 mm\nMur")
    }

    /// Réponse vide ou coupée : le japonais reste à sa place et la ligne est comptée.
    func testNothingIsLostWhenTheModelFails() async throws {
        let out = try await PageTranslation.translate("# 窓\n壁") { _, _ in nil }
        XCTAssertEqual(out, .init(text: "# 窓\n壁", untranslated: 2))
        let empty = try await PageTranslation.translate("窓") { _, _ in "" }
        XCTAssertEqual(empty, .init(text: "窓", untranslated: 1))
    }

    func testFlaws() {
        XCTAssertEqual(PageTranslation.flaws("幅は1,200mmである。", "La largeur est de 1 200 mm."), 0)
        XCTAssertEqual(PageTranslation.flaws("3種類", "Trois types"), 0)
        XCTAssertEqual(PageTranslation.flaws("120cm", "12 cm"), 1)
        XCTAssertEqual(PageTranslation.flaws("窓", "La 窓"), 1)
    }

    /// La consigne ne suppose aucun sujet ; un terme contenu dans un plus long n'est pas imposé.
    func testPromptIsNeutralAndGivesOnlyPresentTerms() {
        let glossary = [("天井", "plafond"), ("天井板", "panneau de plafond"), ("畳", "tatami")]
        for official in [true, false] {
            let prompt = PageTranslation.prompt("天井板", numbered: false, into: "French", glossary: glossary, official: official)
            XCTAssertTrue(prompt.contains("panneau de plafond") && prompt.contains("into French"))
            XCTAssertFalse(prompt.contains("tatami") || prompt.contains("interior") || prompt.contains("textbook") || prompt.contains("[number]"))
            XCTAssertEqual(prompt.components(separatedBy: "plafond").count, 2)
        }
    }
}

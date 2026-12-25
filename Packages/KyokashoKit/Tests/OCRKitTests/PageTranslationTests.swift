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

    /// Recette 1.8.6 (140), page 28 du manuel : « (a) スカーフ / ジョイント » était traduit en deux morceaux.
    func testWrappedLabelIsTranslatedWhole() {
        XCTAssertEqual(PageTranslation.mended("(a) スカーフ\nジョイント\n\n(b) フックドスカーフ\nジョイント"), "(a) スカーフジョイント\n\n(b) フックドスカーフジョイント")
        XCTAssertEqual(PageTranslation.mended("50cm以上の\n不燃材の仕上げの\n下がり壁"), "50cm以上の不燃材の仕上げの下がり壁")
        // Étiquettes séparées, liste, tableau, titre suivant : rien ne bouge.
        for text in ["小屋梁\n軒桁\n垂木", "(a) 床\n(b) 壁", "(a) 床\n壁\n柱", "住宅の\n<table><tr><td>の</td></tr></table>", "壁の\n# 床", "図の\n\n床", "(a) 居間\n食堂", "もの\n床",
                     "床の\n●壁", "床の\n※注意", "壁の\n図6-1 平面図"] {
            XCTAssertEqual(PageTranslation.mended(text), text)
        }
    }

    /// Aucune ligne traduite : la page reçue revient intacte, l'appelant voit qu'il n'y a pas de traduction à garder.
    func testNothingTranslatedGivesBackThePage() async throws {
        let page = "50cm以上の\n下がり壁"
        let out = try await PageTranslation.translate(page) { _, _ in nil }
        XCTAssertEqual(out.text, page)
        XCTAssertGreaterThan(out.untranslated, 0)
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

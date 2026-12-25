// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import OCRKit
import XCTest

final class AILayoutTests: XCTestCase {
    func testStructure() {
        let md = """
        ## 3 ) 木製引き戸
        ### ① 格子戸
        格子戸は木組みの格子に
        ガラスをはめ込むものが**一般的**である。

        <img src="images/bbox_92_223_191_334.jpg" />
        連子(繁)格子戸
        - 障子
        - 襖
        <table><tr><th colspan="2">種類</th></tr><tr><td>障子</td><td rowspan=2>和室</td></tr></table>
        """
        let blocks = AILayout.blocks(md)
        XCTAssertEqual(blocks, [
            .heading(level: 2, text: "3 ) 木製引き戸"),
            .heading(level: 3, text: "① 格子戸"),
            .paragraph("格子戸は木組みの格子にガラスをはめ込むものが一般的である。"),
            .figure(left: 92, top: 223, right: 191, bottom: 334),
            .paragraph("連子(繁)格子戸"),
            .list(["障子", "襖"]),
            .table([[AILayout.Cell(text: "種類", colspan: 2, header: true)],
                    [AILayout.Cell(text: "障子"), AILayout.Cell(text: "和室", rowspan: 2)]]),
        ])
    }

    func testNoForeignMarkupSurvives() {
        let blocks = AILayout.blocks("<script>alert(1)</script>天井<b>と</b>&amp;壁\n<a href=\"x\">床</a>")
        XCTAssertEqual(blocks, [.paragraph("alert(1)天井と&壁床")])
    }

    /// Recette 1.8.6 (140), page 28 du manuel : « Assemblage en chevron » et « Joint » s'affichaient « chevronJoint ».
    func testTranslatedLinesAreNeverGlued() {
        XCTAssertEqual(AILayout.blocks("(a) Assemblage en chevron\nJoint", latin: true), [.paragraph("(a) Assemblage en chevron\nJoint")])
        XCTAssertEqual(AILayout.blocks("Rampe\nNez de marche\nPont", latin: true), [.paragraph("Rampe\nNez de marche\nPont")])
        XCTAssertEqual(AILayout.blocks("on installe\nun palier.", latin: true), [.paragraph("on installe un palier.")])
        XCTAssertEqual(AILayout.blocks("木材を\n接着する。\n次"), [.paragraph("木材を接着する。次")])
        XCTAssertEqual(AILayout.blocks("porte-\nfenêtre à l’\nest", latin: true), [.paragraph("porte-fenêtre à l’est")])
        // Le japonais ne change pas, même entre chiffres et lettres.
        XCTAssertEqual(AILayout.blocks("幅は1200\nmm以上、鉄骨造S\nRC造"), [.paragraph("幅は1200mm以上、鉄骨造SRC造")])
    }

    /// 16/12/2026, page 138 du manuel : « ○読書<br>○化粧 » s'affichait collé sur une ligne.
    func testCellKeepsItsLines() {
        let blocks = AILayout.blocks("<table><tr><th>照度<br>(lx)</th><td>○読書<br/>○<b>化粧</b><BR></td><td></td></tr></table>")
        XCTAssertEqual(blocks, [.table([[AILayout.Cell(text: "照度\n(lx)", header: true),
                                         AILayout.Cell(text: "○読書\n○化粧"), AILayout.Cell(text: "")]])])
        // Retour du fichier HTML : une espace, pas une ligne. Ligne vide voulue : gardée.
        XCTAssertEqual(AILayout.blocks("<table><tr><td>読書<br>\n化粧</td><td>\n食卓\n棚\n</td><td>読書<br><br>化粧<br></td></tr></table>"),
                       [.table([[AILayout.Cell(text: "読書\n化粧"), AILayout.Cell(text: "食卓 棚"), AILayout.Cell(text: "読書\n\n化粧")]])])
    }
}

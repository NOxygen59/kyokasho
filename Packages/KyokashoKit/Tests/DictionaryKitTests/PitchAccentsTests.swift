// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Accents du paquet (`tools/build_pitch_accents.py`) : cherchés sans tout lire, jamais inventés.
final class PitchAccentsTests: XCTestCase {
    private let accents = PitchAccents(Data("""
        # crédit
        スーパー\tすーぱー\t1
        橋\tきょう\t1
        橋\tはし\t2
        端\tはし\t0
        警察官\tけいさつかん\t4,3
        部屋\tへや\t2
        鳥\tとり\t0,3
        鹿\tしか\t2,x

        """.utf8))

    func testAWordIsFoundByItsWritingAndReading() {
        XCTAssertEqual(accents.downsteps("部屋", reading: "へや"), [2])
        XCTAssertEqual(accents.downsteps("端", reading: "はし"), [0])
        XCTAssertEqual(accents.downsteps("橋", reading: "ハシ"), [2], "lecture en katakana")
        XCTAssertEqual(accents.downsteps("スーパー", reading: ""), [1], "mot en kana, sans lecture")
        XCTAssertEqual(accents.downsteps("警察官", reading: "けいさつかん"), [4, 3], "le plus courant d'abord")
    }

    func testAnUnknownAccentStaysUnknown() {
        for (word, reading) in [("橋", "ばし"), ("橋", ""), ("部", "へ"), ("部屋", "へ"), ("", ""), ("鰯", "いわし"), ("# crédit", ""), ("鳥", "とり"), ("鹿", "しか")] {
            XCTAssertEqual(accents.downsteps(word, reading: reading), [], word)
        }
        XCTAssertEqual(PitchAccents(Data()).downsteps("部屋", reading: "へや"), [])
        XCTAssertEqual(PitchAccents(Data("部屋".utf8)).downsteps("部屋", reading: "へや"), [])
    }

    func testCurveShowsTheParticle() {
        // 端 et 橋 ne se distinguent que par la particule, le dernier point.
        XCTAssertEqual(PitchCurve(reading: "ハシ", downstep: 0)?.highs, [false, true, true])
        XCTAssertEqual(PitchCurve(reading: "はし", downstep: 2)?.highs, [false, true, false])
        XCTAssertEqual(PitchCurve(reading: "はし", downstep: 1)?.highs, [true, false, false])
        XCTAssertEqual(PitchCurve(reading: "きゃく", downstep: 0)?.morae, ["きゃ", "く"])
        XCTAssertEqual(PitchCurve(reading: "チョコ", downstep: 1)?.morae, ["チョ", "コ"], "un mot en katakana le reste")
        XCTAssertNil(PitchCurve(reading: "", downstep: 0))
        XCTAssertNil(PitchCurve(reading: "はし", downstep: 3), "accent plus loin que le mot")
    }

    func testOnlyTheNumbersWrittenByTheAppBecomeCurves() {
        XCTAssertEqual(PitchCurve.numbers(""), [])
        XCTAssertEqual(PitchCurve.numbers("[2]"), [2])
        XCTAssertEqual(PitchCurve.numbers("[0] [3]"), [0, 3])
        for text in ["1", "1]", "[1", "[1],[2]", "[1]  [2]", "[1] ?", "haut", " "] { XCTAssertNil(PitchCurve.numbers(text), text) }
    }

    func testCardDrawingHasNoSpanAndEscapesTheReading() {
        let svg = PitchCurve(reading: "へや", downstep: 2)!.svg
        XCTAssertTrue(svg.hasPrefix("<svg") && svg.hasSuffix("</svg>") && !svg.contains("<span"), "« .meta span » du modèle de carte l'habillerait")
        XCTAssertEqual(svg.components(separatedBy: "<circle").count, 4)
        XCTAssertFalse(PitchCurve(reading: "<b>", downstep: 0)!.svg.contains("<b>"))
    }

    func testAWordWithoutInstalledAccentsGetsTheOnesOfTheApp() {
        var renderer = GlossaryRenderer()
        renderer.accents = { [accents] in accents.downsteps($0, reading: $1) }
        func term(_ pitches: [TermResult.Pitch]) -> TermResult {
            TermResult(expression: "部屋", reading: "へや", matchedText: "部屋", inflectionRules: [], definitions: [], frequencies: [], pitches: pitches, ipa: [])
        }
        XCTAssertTrue(renderer.page(terms: [term([])], dictionaries: []).contains("UniDic · Kanjium"))
        let own = renderer.page(terms: [term([.init(dictionaryTitle: "NHK", downstep: 1, pattern: nil, tags: [])])], dictionaries: [])
        XCTAssertTrue(own.contains("NHK") && !own.contains("UniDic · Kanjium"), "un dictionnaire d'accents installé garde la main")
        let kana = TermResult(expression: "スーパー", reading: "", matchedText: "スーパー", inflectionRules: [], definitions: [], frequencies: [], pitches: [], ipa: [])
        XCTAssertTrue(renderer.page(terms: [kana], dictionaries: []).contains("UniDic · Kanjium"), "un mot sans lecture séparée se dessine aussi")
        renderer.options.showPitch = false
        XCTAssertFalse(renderer.page(terms: [term([])], dictionaries: []).contains("UniDic · Kanjium"))
    }
}

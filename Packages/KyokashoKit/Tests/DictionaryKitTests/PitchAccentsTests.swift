// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit
import YomitanKit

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

    private func line(_ word: String, _ reading: String, _ downstep: Int) -> PitchLine? { PitchLine(JapaneseText.distributeFurigana(word, reading), downstep: downstep) }

    func testTheLineFollowsEveryKanaAndTheParticle() {
        // 端 et 橋 ne se distinguent que par la particule.
        XCTAssertEqual(line("端", "はし", 0)?.particle.highs, [true])
        XCTAssertEqual(line("橋", "はし", 2)?.particle.highs, [false])
        XCTAssertEqual(line("箸", "はし", 1)?.pieces.map(\.highs), [[true, false]])
        XCTAssertEqual(line("書き上げる", "かきあげる", 4)?.pieces.map(\.highs), [[false], [true], [true], [true, false]])
        XCTAssertEqual(line("客", "きゃく", 0)?.pieces.map(\.highs), [[false, false, true]], "きゃ est un seul son")
        XCTAssertEqual(line("プラン", "", 1)?.pieces.map(\.highs), [[true, false, false]], "un mot en kana n'a pas de furigana")
        XCTAssertNil(line("橋", "はし", 3), "accent plus loin que le mot")
        XCTAssertNil(PitchLine([], downstep: 0))
    }

    func testPiecesMeetHalfwayBetweenHighAndLow() {
        let pieces = line("書き上げる", "かきあげる", 4)!.pieces
        guard case .curve(_, _, let end)? = pieces[0].strokes(high: false).last, case .move(let start)? = pieces[1].strokes(high: true).first else { return XCTFail("montée coupée") }
        XCTAssertEqual(end, CGPoint(x: 1, y: 0.5))
        XCTAssertEqual(start, CGPoint(x: 0, y: 0.5))
        XCTAssertEqual(pieces[0].strokes(high: true), [])
        XCTAssertEqual(pieces[2].strokes(high: true), [.move(CGPoint(x: 0, y: 0)), .line(CGPoint(x: 1, y: 0))], "あ reste haut entre deux sons hauts")
    }

    func testOnlyTheNumbersWrittenByTheAppBecomeALine() {
        XCTAssertEqual(PitchLine.numbers(""), [])
        XCTAssertEqual(PitchLine.numbers("[2]"), [2])
        XCTAssertEqual(PitchLine.numbers("[0] [3]"), [0, 3])
        for text in ["1", "1]", "[1", "[1],[2]", "[1]  [2]", "[1] ?", "haut", " "] { XCTAssertNil(PitchLine.numbers(text), text) }
    }

    func testCardWordKeepsItsFuriganaAndEscapesTheText() {
        let html = line("食べる", "たべる", 2)!.html(color: "#ff0000")
        XCTAssertTrue(html.contains(">た</span>食</span>") && html.contains(">べる</span>"), html)
        XCTAssertFalse(html.contains("["), "un crochet serait relu comme un furigana d'Anki")
        XCTAssertFalse(line("<b>", "", 0)!.html(color: "red").contains("<b>"))
    }

    func testAWordWithoutInstalledAccentsGetsTheOnesOfTheApp() {
        var renderer = GlossaryRenderer()
        renderer.accents = { [accents] in accents.downsteps($0, reading: $1) }
        func term(_ pitches: [TermResult.Pitch]) -> TermResult {
            TermResult(expression: "部屋", reading: "へや", matchedText: "部屋", inflectionRules: [], definitions: [], frequencies: [], pitches: pitches, ipa: [])
        }
        let page = { (terms: [TermResult]) in renderer.page(terms: terms, dictionaries: []) }, trace = "<svg class=\"voice\"", list = "<div class=\"pitches\">"
        XCTAssertTrue(page([term([])]).contains(trace) && !page([term([])]).contains(list), "les accents de l'app : un trait sur le mot, rien de plus")
        let own = page([term([.init(dictionaryTitle: "NHK", downstep: 1, pattern: nil, tags: [])])])
        XCTAssertTrue(own.contains(trace) && own.contains(list) && own.contains("NHK"), "un dictionnaire d'accents installé garde son dessin")
        XCTAssertNotEqual(own.components(separatedBy: trace)[1], page([term([])]).components(separatedBy: trace)[1], "et la main sur le trait")
        let kana = TermResult(expression: "スーパー", reading: "", matchedText: "スーパー", inflectionRules: [], definitions: [], frequencies: [], pitches: [], ipa: [])
        XCTAssertTrue(page([kana]).contains(trace), "un mot sans lecture séparée a son trait aussi")
        let kanaOwn = TermResult(expression: "スーパー", reading: "", matchedText: "スーパー", inflectionRules: [], definitions: [], frequencies: [], pitches: [.init(dictionaryTitle: "NHK", downstep: 1, pattern: nil, tags: [])], ipa: [])
        XCTAssertTrue(page([kanaOwn]).contains("NHK"), "son dessin reste aussi")
        let shape = page([term([.init(dictionaryTitle: "NHK", downstep: 0, pattern: "LH", tags: [])])])
        XCTAssertTrue(shape.contains(list) && !shape.contains(trace), "un motif garde son seul dessin")
        let big = renderer.page(word: [term([])], source: nil, dictionaries: [])
        XCTAssertTrue(big.contains("--n:2.34") && big.contains(".after{width:.34em;margin-right:-.34em}"), "le bout de trait a sa place, et ne passe jamais seul à la ligne")
        XCTAssertTrue(big.contains(".headword.big .voiced{display:inline-block;padding-top:.1em}"), "le haut du trait n'est pas coupé")
        renderer.options.showFurigana = false
        let plain = renderer.page(terms: [term([])], dictionaries: [])
        XCTAssertTrue(plain.contains(trace) && !plain.contains("<rt>") && plain.contains("<span class=\"reading\">へや</span>"), "furigana coupés : le trait et la lecture à côté restent")
        renderer.options.showPitch = false
        XCTAssertFalse(renderer.page(terms: [term([])], dictionaries: []).contains(trace))
    }
}

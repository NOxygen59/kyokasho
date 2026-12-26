// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import MorphologyKit
import XCTest
@testable import GrammarKit

final class GrammarBookTests: XCTestCase {
    private let points = GrammarBook.shared.points

    func testEveryEntryIsCompleteAndReadable() {
        XCTAssertGreaterThanOrEqual(points.count, 60)
        XCTAssertEqual(Set(points.map(\.id)).count, points.count, "identifiants uniques")
        for point in points {
            XCTAssertTrue(GrammarBook.levels.contains(point.level), point.id)
            XCTAssertFalse([point.title, point.meaning, point.construction, point.explanation, point.trap].contains(""), point.id)
            XCTAssertGreaterThanOrEqual(point.examples.count, 2, point.id)
            for id in point.close { XCTAssertNotNil(GrammarBook.shared.point(id), "\(point.id) → \(id)") }
            XCTAssertFalse(point.close.contains(point.id), point.id)
            for pattern in point.patterns { XCTAssertNotNil(GrammarPattern(pattern), "\(point.id) : \(pattern)") }
        }
    }

    /// Une carte de révision garde l'identifiant de sa fiche : en retirer ou en renommer un casserait la carte.
    func testPublishedIdentifiersNeverChange() {
        let published = """
            te-kudasai naide-kudasai tai mae-ni te-kara te-iru-cours te-iru-etat kara tari hou-ga-ii te-mo-ii nakute-mo-ii
            te-wa-ikenai nakereba-naranai ta-koto-ga-aru koto-ga-dekiru to-omou tsumori ba to to-yoi tara nagara te-mo noni node
            you-ni-suru you-ni-naru no-you-ni sugiru yasui nikui tame-ni-but hazu te-oku te-shimau te-miru te-hoshii kamo-shirenai
            sou-apparence sou-oui-dire zu-ni nai-you-ni tame-cause baai hitsuyou-ga-aru ni-tsuite to-shite ni-yoru-to tabi-ni
            okage-de sei-de ta-bakari ni-totte wake-dewa-nai uchi-ni mama toori dake-de-naku to-wa ba-hodo koto-consigne
            suru-ue-de ni-shitagatte-mesure ni-shitagatte-regle wo-mochiite ni-oujite ni-motozuite ni-oite ni-kansuru ta-ue-de
            ni-kuwaete mono-no zaru-o-enai beki wo-chuushin-ni ni-sakidatte ni-watatte ippou-de kanenai wo-towazu ni-kagirazu
            koto-naku beku ni-sokushite wo-fumaete yogi-naku ya-ina-ya ni-taru
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        XCTAssertEqual(published.count, 89)
        XCTAssertEqual(Set(published).subtracting(points.map(\.id)), [])
    }

    func testPatternsRejectWhatTheyCannotRead() {
        for bad in ["", "{動詞", "(て", "!て", "(て)", "て}"] { XCTAssertNil(GrammarPattern(bad), bad) }
    }

    func testSentencesJoinLinesAndSplitParagraphs() {
        XCTAssertEqual(GrammarBook.sentences("壁を塗る前に、\n表面をきれいにする。次の文です。\n\n見出し"), ["壁を塗る前に、表面をきれいにする。", "次の文です。"])
    }

    /// Chaque exemple montre sa tournure ; chaque phrase voisine y échappe.
    func testExamplesAreFoundAndNeighboursAreNot() throws {
        guard let unidic = ProcessInfo.processInfo.environment["KYOKASHO_UNIDIC"] else { throw XCTSkip("UniDic absent") }
        let mecab = try MeCab(dictionary: URL(fileURLWithPath: unidic))
        func found(_ text: String) -> Set<String> { Set(GrammarBook.shared.matches(in: text, mecab.tokens).map(\.point)) }
        for point in points where point.isSearched {
            for example in point.examples { XCTAssertTrue(found(example.ja).contains(point.id), "\(point.id) : \(example.ja)") }
            for sentence in point.avoided { XCTAssertFalse(found(sentence).contains(point.id), "\(point.id) : \(sentence)") }
        }
    }
}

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
            masen-ka mashou ta-ato-de toki yori-hou-ga ichiban ga-hoshii ni-iku ku-naru ku-suru mou-ta mada-te-inai ga-dekiru
            kara-made ya-nado dake shika-nai no-ga-suki ga-mais keredo nai-de deshou no-da kata te-ageru te-kureru te-morau ukemi
            kanou shieki shieki-ukemi you-to-omou you-to-suru te-aru te-iku te-kuru hajimeru dasu tsuzukeru owaru nasai
            na-interdit shi ka-dou-ka ka-indirect toka to-iu mitai you-da rashii garu sa te-yokatta ba-yokatta tara-dou hodo-nai
            made-ni aida tokoro nara you-ni-iu no-ni-usage bakari ni-mieru zutsu nakute-cause koto-ni-suru koto-ni-naru tame-no
            ni-taishite ni-yotte ni-kurabete kuse-ni wake-da wake-ga-nai wake-ni-wa-ikanai hazu-ga-nai koto-wa-nai ppoi gachi
            tsuide-ni kawari-ni tatoe-te-mo sae sae-ba koso tokoro-datta to-shitara to-shite-mo te-hajimete te-irai saichuu kiru
            kakeru naosu au nanka nado-critique kurai hodo to-tomo-ni to-doujini to-iu-yori to-wa-kagiranai ni-chigai-nai
            ni-kimatte-iru ni-suginai kara-kakete wo-tsuujite wo-hajime wo-moto-ni ni-tomonatte ni-tsurete ni-awasete ni-mukete
            muke sou-ni-nai you-ga-nai kanousei-ga-aru koto-kara koto-ni-yori to-iu-koto-da de-wa-naku igai goto-ni oki-ni mono-da
            to-ieba to-itte-mo kekka tochuu-de tatan osore-ga-aru sai-ni you-na-ki-ga-suru darake ijou-wa ue-ni kagiri dokoro-ka
            dokoro-dewa-nai mai mai-ga gatai gimi ni-hoka-naranai ni-kakawarazu ni-mo-kakawarazu ni-kakawaru ni-kagitte ni-kagiru
            ni-atatte ni-saishite ni-hanshite ni-kotaete ni-sotte wo-kikkake-ni wo-megutte nuki-de no-moto-de kara-ni-wa
            kara-to-itte kara-miru-to amari ageku sue-ni ka-no-you-ni tsutsu-aru tsutsu nagara-mo te-tamaranai zu-ni-wa-irarenai
            hanmen wari-ni ni-shite-wa dake-ni bakari-ka bakari-ni nomi-narazu nomi to-shite-wa to-iu-mono-dewa-nai mono-nara
            mono-dakara koto-da koto-ni eru te-wa-irarenai shidai shidai-de ippou-da oyobi matawa to-suru to-sareru sura
            mono-to-suru wo-motte to-atte to-areba nakushite nashi-ni nari ga-hayai-ka soba-kara gatera katawara to-wa-ie
            to-iedomo ba-koso nari-ni ni-itaru ni-todomarazu ni-kakatte-iru wo-kawakiri-ni wo-kagiri-ni wo-hete yue-ni gotoki taru
            tari-tomo made-mo-nai kirai-ga-aru te-yamanai ni-katakunai ni-tae-nai nai-mono-demo-nai zu-ni-wa-okanai n-bakari-ni
            n-ga-tame to-aimatte ikan mono-wo ni-mo-mashite wo-mono-tomo-sezu kiwamarinai mamire ni-hikikae
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        XCTAssertEqual(Set(published).count, 327)
        XCTAssertEqual(Set(published).subtracting(points.map(\.id)), [])
    }

    func testTranslatedEntriesCarryTheirMark() throws {
        let entry = { (mark: String) in
            Data("""
                [{"id":"nj-okageka","title":"〜おかげか","level":"N2","meaning":"grâce à","construction":"c","explanation":"e","trap":"","close":[],
                "examples":[{"ja":"薬のおかげか治った。","fr":"f"\(mark)}],"patterns":[],"avoided":[]}]
                """.utf8)
        }
        let point = try XCTUnwrap(GrammarBook.read(entry(#","mark":[2,6]"#)).first)
        XCTAssertTrue(point.isTranslated)
        XCTAssertFalse(point.isSearched)
        XCTAssertEqual(point.examples[0].marked, 2..<6)
        for bad in ["", #","mark":[6,2]"#, #","mark":[2]"#, #","mark":[2,60]"#] { XCTAssertNil(try GrammarBook.read(entry(bad))[0].examples[0].marked, bad) }
        XCTAssertFalse(points.contains(where: \.isTranslated), "les fiches traduites ne sont pas dans le dépôt")
        XCTAssertNil(GrammarBook.loadError)
    }

    /// Fiches traduites du NINJAL, hors du dépôt : `KYOKASHO_FICHES` donne leur fichier.
    func testTranslatedEntriesAreCompleteAndFound() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["KYOKASHO_FICHES"] else { throw XCTSkip("fiches traduites absentes") }
        let translated = try GrammarBook.read(Data(contentsOf: URL(fileURLWithPath: path)))
        let book = GrammarBook(points: points + translated)
        XCTAssertEqual(Set(book.points.map(\.id)).count, points.count + translated.count, "identifiants uniques")
        for point in translated {
            XCTAssertTrue(point.isTranslated && GrammarBook.levels.contains(point.level), point.id)
            XCTAssertFalse([point.title, point.meaning, point.construction, point.explanation].contains(""), point.id)
            XCTAssertGreaterThanOrEqual(point.examples.count, 2, point.id)
            for example in point.examples { XCTAssertNotNil(example.marked, "\(point.id) : \(example.ja)"); XCTAssertFalse(example.fr.isEmpty, point.id) }
            for pattern in point.patterns { XCTAssertNotNil(GrammarPattern(pattern), "\(point.id) : \(pattern)") }
        }
        guard let unidic = environment["KYOKASHO_UNIDIC"] else { return }
        let mecab = try MeCab(dictionary: URL(fileURLWithPath: unidic))
        for point in translated where point.isSearched {
            let found = point.examples.filter { example in book.matches(in: example.ja, mecab.tokens).contains { $0.point == point.id } }
            XCTAssertFalse(found.isEmpty, "\(point.id) : aucun de ses exemples n'est trouvé")
        }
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
        let pause = "夏休みの間、田舎にいた。"
        let match = try XCTUnwrap(GrammarBook.shared.matches(in: pause, mecab.tokens).first { $0.point == "aida" })
        XCTAssertEqual((match.sentence as NSString).substring(with: match.range), "夏休みの間", "sans la virgule")
        for point in points where point.isSearched {
            for example in point.examples { XCTAssertTrue(found(example.ja).contains(point.id), "\(point.id) : \(example.ja)") }
            for sentence in point.avoided { XCTAssertFalse(found(sentence).contains(point.id), "\(point.id) : \(sentence)") }
        }
    }

    func testAPointIsFoundByItsNameInAQuestion() {
        func named(_ run: String) -> [String] { GrammarBook.shared.named(in: run).map(\.title) }
        XCTAssertTrue(named("わけだ").contains { $0.contains("わけだ") }, "\(named("わけだ"))")
        XCTAssertTrue(named("〜てはじめて").contains("〜てはじめて"))
        XCTAssertEqual(named("昨日食べたとき"), [])
        XCTAssertEqual(named("素晴らしい"), [], "らしい n'y est pas une tournure")
        XCTAssertEqual(named("おいしそうだ"), [])
        XCTAssertEqual(named("東京"), [])
    }
}

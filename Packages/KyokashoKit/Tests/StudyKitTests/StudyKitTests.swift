// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GrammarKit
@testable import MorphologyKit
import XCTest
import ZIPFoundation
@testable import StudyKit

/// Phrases écrites pour ces tests : aucun texte de manuel dans le dépôt.
final class StudyKitTests: XCTestCase {
    // MARK: - Lecture imprimée

    func testReadingLineConfirmsKanji() {
        let rubies = ReadingCheck.rubies("赤い車を買った、昨日。", reading: "あかいくるまをかった、きのう。")
        XCTAssertEqual(rubies?.map(\.reading), ["あか", "くるま", "か", "きのう"])
        XCTAssertEqual(rubies?.map(\.start), [0, 2, 4, 8])
        XCTAssertNil(ReadingCheck.rubies("赤い車を買った。", reading: "あかいくるまがかった。"), "les kana des deux lignes diffèrent")
        XCTAssertNil(ReadingCheck.rubies("赤い車", reading: "あかいく るまとあおいふねとしろいとり"), "un kanji ne se lit pas en vingt kana")
        XCTAssertEqual(ReadingCheck.rubies("4年ごとに", reading: "4ねんごとに")?.map(\.reading), ["ねん"], "le chiffre reste hors du furigana")
        XCTAssertNil(ReadingCheck.rubies("sameに赤い", reading: "ちなみにあかい"), "un mot latin en minuscules ne cache pas des kana")
    }

    /// Deux mots en kanjis de part et d'autre d'une virgule : 来月 ne se lit pas « ら ».
    func testACommaSharesTheReading() {
        XCTAssertEqual(ReadingCheck.rubies("来月、町に行く。", reading: "らいげつ、まちにいく。")?.map(\.reading), ["らいげつ", "まち", "い"])
        XCTAssertEqual(ReadingCheck.rubies("昨日、私は寝た。", reading: "kinou, watashi wa neta.")?.map(\.reading), ["きのう", "わたし", "ね"])
        XCTAssertEqual(ReadingCheck.rubies("服を作って", reading: "fuku o tukutte")?.map(\.reading), ["ふく", "つく"])
        XCTAssertEqual(ReadingCheck.rubies("昨日、私は寝た。", reading: "kinou watashi wa neta.")?.map(\.reading), ["きのう", "わたし", "ね"])
        XCTAssertEqual(ReadingCheck.rubies("来月、町に行く。", reading: "らいげつまちにいく")?.map(\.reading), ["い"], "rien ne dit où finit 来月 : pas de furigana")
        XCTAssertEqual(ReadingCheck.rubies("A 町から 90 円", reading: "A まちから 90 えん")?.map(\.reading), ["まち", "えん"], "une lettre ou un chiffre se lit tel quel")
        XCTAssertEqual(ReadingCheck.rubies("400字、書く", reading: "400 じ かく")?.map(\.reading), [], "書 n'est jamais lu « じか »")
        XCTAssertEqual(ReadingCheck.rubies("東京 大阪 90 円", reading: "とうきょう おおさか 90 えん")?.map(\.reading), ["えん"], "大阪 ne prend pas la place de 90")
        XCTAssertEqual(ReadingCheck.rubies("来月、町に行く。", reading: "らい げつ まち に いく")?.map(\.reading), ["い"], "un espace peut tomber au milieu d'un mot")
    }

    func testLatinReadingLine() {
        XCTAssertEqual(ReadingCheck.rubies("私は新車を買った。", reading: "watashi wa shinsha o katta.")?.map(\.reading), ["わたし", "しんしゃ", "か"])
        XCTAssertEqual(ReadingCheck.rubies("大きなケーキと女の人", reading: "ookina keeki to onna no hito")?.map(\.reading), ["おお", "おんな", "ひと"])
        XCTAssertNil(ReadingCheck.rubies("私は車を買った。", reading: "watashi wa kuruma ga katta."))
        XCTAssertTrue(LessonPages.isLatinReading("kare wa mainichi hashitteiru"))
        XCTAssertTrue(LessonPages.isLatinReading("Betsu ni ii desu."))
        XCTAssertFalse(LessonPages.isLatinReading("He runs in the park every single day."))
    }

    func testCopiedSentenceIsNotAReading() {
        XCTAssertNil(ReadingCheck.rubies("猫がここにいます。", reading: "猫がここにいます。"))
        XCTAssertNotNil(ReadingCheck.rubies("第3回です。", reading: "だい3かいです。"))
    }

    /// Une longue phrase fautive ne doit pas prendre un temps exponentiel.
    func testHopelessLineEndsQuickly() {
        let sentence = String(repeating: "山のの川", count: 40) + "だ", reading = String(repeating: "の", count: 300)
        let start = Date()
        XCTAssertNil(ReadingCheck.rubies(sentence, reading: reading))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    // MARK: - Pages

    static let pages: [Int: String] = [
        0: "Cours N4 de démonstration",
        3: """
        # つもりで

        ## Meaning

        with the intention of; planning to

        ## How To Use

        <table><tr><td>Verb (dictionary)</td><td rowspan="2">つもりで</td></tr><tr><td>Verb ない</td></tr></table>

        Learn Japanese grammar: つもりで (tsumori de). Meaning: with the intention of.

        Often used in speech.

        - Page 2

        泳ぐつもりです。
        oyogu tsumori desu.
        I plan to swim.

        $$
        \\text{泳ぐ} = \\text{to swim}
        $$

        ## Example Sentences

        1. 走るつもりで靴を買った。

        はしるつもりでくつをかった。

        I bought shoes planning to run.

        2. A: 山へ行くの？

        B: 登るつもりで来た。
        A: やまへいくの？ B: のぼるつもりできた。
        Are you going to the mountain? I came to climb.

        JLPTsensei.com

        Page 3 of 540
        """,
        4: "3. 泊まるつもりで荷物を持った。\n\nとまるつもりでにもつをもった。\nI brought my bags to stay.\n\n## 4. 泳ぐつもりで海へ来た。\n\nおよぐつもりでうみへきた。\nI came to the sea to swim.\n\n5. 休むつもりで早く帰った。\n休むつもりで早く帰った。\nI went home early to rest.",
        // L'IA a oublié le # d'un titre d'une lettre.
        5: "ね\n\n## Meaning\n\nisn't it\n\n## How To Use\n\nphrase + ね\n\n## Example Sentences\n\n1. いい天気ですね。\nii tenki desu ne.\nNice weather, isn't it?",
        6: "# つもりで\n\n## Meaning\n\nas if\n\n## How To Use\n\n<table><tr><td>Verb た</td><td>つもりで</td></tr></table>\n\n## Example Sentences\n\n1. 死んだつもりで働く。\nしんだつもりではたらく。\nI work as if I had died.",
    ]

    func testLessonPages() throws {
        let book = try ManualReader.read(id: "livre", title: "Démo", pages: Self.pages, tokens: nil)
        XCTAssertEqual(book.level, "N4")
        XCTAssertEqual(book.lessons.map(\.id), ["つもりで", "ね", "つもりで-2"])
        XCTAssertEqual(book.lessons[0].forms, [["Verb (dictionary)", "つもりで"], ["Verb ない", "つもりで"]])
        XCTAssertEqual(book.lessons[0].notes, ["Often used in speech.", "泳ぐつもりです。", "I plan to swim.", "泳ぐ = to swim"])
        XCTAssertEqual(book.lessons[1].forms, [["phrase", "ね"]])
        let sentences = book.sentences.filter { $0.lesson == "つもりで" }
        XCTAssertEqual(sentences.map(\.id), ["つもりで#1", "つもりで#2", "つもりで#3", "つもりで#4", "つもりで#5"])
        XCTAssertEqual(sentences.map(\.page), [3, 3, 4, 4, 4])
        XCTAssertEqual(sentences.map(\.state), [.sure, .sure, .sure, .sure, .incomplete], "la 5 répète la phrase au lieu de sa lecture")
        XCTAssertEqual(sentences[4].ja, "休むつもりで早く帰った。")
        XCTAssertEqual(sentences[0].mark.map { String(Array(sentences[0].ja)[$0]) }, "つもりで")
        XCTAssertEqual(book.sentences.first { $0.lesson == "ね" }?.state, .sure)
    }

    func testUnknownLayoutGuessesNothing() throws {
        let book = try ManualReader.read(id: "x", title: "Autre N3", pages: [0: "# 第一課\n\n今日はいい天気です。", 1: "練習"], tokens: nil)
        XCTAssertNil(book.layout)
        XCTAssertTrue(book.lessons.isEmpty && book.sentences.isEmpty)
        XCTAssertEqual(book.level, "N3")
        let words = Dictionary(uniqueKeysWithValues: ["猫", "犬", "鳥", "魚"].enumerated().map { ($0, "# \($1)\n\n## Meaning\n\nan animal") })
        XCTAssertNil(try ManualReader.read(id: "x", title: "Lexique", pages: words, tokens: nil).layout, "un lexique n'est pas un manuel de grammaire")
        XCTAssertEqual(ManualReader.level(title: "Ｎ１ 文法", pages: []), "N1")
        XCTAssertEqual(ManualReader.level(title: "N20 truc", pages: []), "")
    }

    // MARK: - Deux lectures

    private func token(_ surface: String, _ reading: String, _ pos: [String], at start: Int, lemma: String? = nil, form: String = "") -> MeCab.Token {
        MeCab.Token(surface: surface, range: NSRange(location: start, length: surface.utf16.count), reading: reading, lemma: lemma ?? surface, pos: pos, form: form)
    }

    /// « はしごを かけます » montre かける même si l'analyseur n'y voit pas ce mot ; au moindre doute, rien n'est surligné.
    func testAWordIsFoundInItsOwnSentence() {
        XCTAssertEqual(StudySpelling.place(of: "かける", reading: "かける", in: "はしごを かけます。"), 5..<7)
        XCTAssertEqual(StudySpelling.place(of: "法律", reading: "ほうりつ", in: "大学でほうりつを学ぶ"), 3..<7)
        XCTAssertNil(StudySpelling.place(of: "差す", reading: "さす", in: "かさを さしています。"))
        XCTAssertNil(StudySpelling.place(of: "いす", reading: "いす", in: "いすと いす"))
    }

    /// « 食べすぎる », « 遅すぎる » et « 降りそう » ne se coupent jamais en deux morceaux ; « 本を | 食べる » se coupe.
    func testAStemKeepsItsEnding() {
        let verb = ["動詞", "非自立可能"], end = token("すぎる", "すぎる", verb, at: 2)
        func cuts(_ text: String, _ tokens: [MeCab.Token]) -> [Int] { SentenceWords(text, tokens, rubies: []).cuts }
        XCTAssertEqual(cuts("食べすぎる", [token("食べ", "たべ", ["動詞", "一般"], at: 0, form: "連用形-一般"), end]), [0])
        XCTAssertEqual(cuts("遅すぎる", [token("遅", "おそ", ["形容詞", "一般"], at: 0, form: "語幹-一般"), token("すぎる", "すぎる", verb, at: 1)]), [0])
        XCTAssertEqual(cuts("降りそう", [token("降り", "ふり", ["動詞", "一般"], at: 0, form: "連用形-一般"), token("そう", "そう", ["形状詞", "助動詞語幹"], at: 2)]), [0])
        XCTAssertEqual(cuts("本をすぎる", [token("本", "ほん", ["名詞"], at: 0), token("を", "を", ["助詞"], at: 1), end]), [0, 2])
    }

    func testIsolatedMisreadingIsRepaired() {
        let sentence = "残念だ", noun = ["名詞", "普通名詞", "一般"]
        let tokens = [token("残念", "ざんねん", noun, at: 0), token("だ", "だ", ["助動詞"], at: 2)]
        func settled(_ reading: String, heard times: Int) -> SentenceWords {
            var words = SentenceWords(sentence, tokens, rubies: [.init(start: 0, end: 2, reading: reading)]), heard = HeardReadings()
            for _ in 0..<times { words.tell(&heard) }
            words.settle(heard)
            return words
        }
        XCTAssertEqual(settled("ざっねん", heard: 1).rubies.map(\.reading), ["ざんねん"], "une lettre d'écart, vue une fois : faute de l'IA")
        XCTAssertEqual(settled("ざっねん", heard: 1).words.map(\.isSure), [false])
        XCTAssertEqual(settled("ざんねん", heard: 1).words.map(\.isSure), [true])
        XCTAssertEqual(settled("ざんれん", heard: 3).rubies.map(\.reading), ["ざんねん"], "la même faute répétée reste une faute")
        XCTAssertEqual(settled("ほとけ", heard: 3).words.map(\.reading), ["ほとけ"], "une lecture que le livre répète est la bonne")
        let odd = settled("ほとけ", heard: 1)
        XCTAssertTrue(odd.isUnusual && odd.words.isEmpty && odd.rubies.isEmpty, "pas de furigana peut-être faux")
    }

    /// « くににかえる » : le に de la particule n'est pas la fin de くに, même si le livre répète la phrase.
    func testAParticleDoesNotTakeTheEndOfAWord() throws {
        let sentence = "国に帰る", noun = ["名詞", "普通名詞", "一般"]
        let tokens = [token("国", "くに", noun, at: 0), token("に", "に", ["助詞"], at: 1), token("帰る", "かえる", ["動詞", "一般"], at: 2, form: "終止形-一般")]
        var words = SentenceWords(sentence, tokens, rubies: try XCTUnwrap(ReadingCheck.rubies(sentence, reading: "くににかえる"))), heard = HeardReadings()
        for _ in 0..<3 { words.tell(&heard) }
        words.settle(heard)
        XCTAssertEqual(words.rubies.map(\.reading), ["くに", "かえ"])
        XCTAssertEqual(words.words.map(\.reading), ["くに", "かえる"])
        XCTAssertTrue(words.words.allSatisfy(\.isSure))
    }

    /// L'analyseur lit chaque mot seul ; le livre lit la suite, et chaque mot garde sa part.
    func testJoinedWordsShareTheirReading() {
        func split(_ text: String, _ words: [(String, String)], isVerb: Bool = false) -> [String]? { JoinedReadings.split(text, words.map { .init(surface: $0.0, reading: $0.1, isVerb: isVerb) }) }
        XCTAssertEqual(split("きんようび", [("金曜", "きんよう"), ("日", "ひ")]), ["きんよう", "び"])
        XCTAssertEqual(split("かいものぶくろ", [("買い物", "かいもの"), ("袋", "ふくろ")]), ["かいもの", "ぶくろ"])
        XCTAssertEqual(split("いっしゅうかん", [("一", "いち"), ("週間", "しゅうかん")]), ["いっ", "しゅうかん"])
        XCTAssertEqual(split("さんじゅっぷん", [("30", "30"), ("分", "ふん")]), ["さんじゅっ", "ぷん"])
        XCTAssertEqual(split("がつ", [("4", "4"), ("月", "がつ")]), ["", "がつ"])
        XCTAssertNil(split("こんごぶえる", [("今後", "こんご"), ("増える", "ふえる")], isVerb: true), "un verbe ne change pas de premier son")
        XCTAssertNil(split("こじんでき", [("個人", "こじん"), ("的", "てき")]))
        XCTAssertNil(split("きんようぴ", [("金曜", "きんよう"), ("日", "ひ")]))
        XCTAssertNil(split("きねんぴ", [("記念", "きねん"), ("日", "ひ")]))
        XCTAssertEqual(split("せいねんがっぴ", [("生年", "せいねん"), ("月", "がつ"), ("日", "ひ")]), ["せいねん", "がっ", "ぴ"])
        XCTAssertNil(split("じゅっぷん", [("30", "30"), ("分", "ふん")]), "dix minutes ne sont pas trente")
        XCTAssertEqual(split("にせんいちねん", [("2001", "2001"), ("年", "ねん")]), ["にせんいち", "ねん"])
        XCTAssertEqual(split("ごせんえん", [("5", "5"), ("千", "せん"), ("円", "えん")]), ["ご", "せん", "えん"])
        XCTAssertEqual(split("ふつかまえ", [("二", "ふた"), ("日", "か"), ("前", "まえ")]), ["ふつ", "か", "まえ"])
        XCTAssertEqual(split("とおか", [("10", "10"), ("日", "か")]), ["とお", "か"])
        XCTAssertNil(split("ふたか", [("二", "ふた"), ("日", "か")]))
        XCTAssertNil(split("ふつにち", [("二", "ふた"), ("日", "か")]))
        XCTAssertEqual(split("じゅうごにち", [("十", "じゅう"), ("五", "ご"), ("日", "にち")]), ["じゅう", "ご", "にち"])
        // Chaque jour du mois, en kanji coupés, en un seul nombre et en chiffres, quoi qu'en dise l'analyseur.
        let kanji = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九"], units = ["", "いち", "に", "さん", "よん", "ご", "ろく", "なな", "はち", "きゅう"]
        let dates = [2: "ふつか", 3: "みっか", 4: "よっか", 5: "いつか", 6: "むいか", 7: "なのか", 8: "ようか", 9: "ここのか", 10: "とおか", 14: "じゅうよっか", 17: "じゅうしちにち", 19: "じゅうくにち", 20: "はつか", 24: "にじゅうよっか",
                     27: "にじゅうしちにち", 29: "にじゅうくにち"]
        for day in 2...31 {
            let (tens, unit) = (day / 10, day % 10), ten = tens == 0 ? "" : (tens == 1 ? "" : units[tens]) + "じゅう"
            let heard = dates[day] ?? ten + units[unit] + "にち"
            let parts = (tens == 0 ? [] : [((tens == 1 ? "" : kanji[tens]) + "十", ten)]) + (unit == 0 ? [] : [(kanji[unit], units[unit])])
            for number in [parts, [(parts.map(\.0).joined(), ten + units[unit])], [("\(day)", "\(day)")]] {
                XCTAssertEqual(split(heard, number + [("日", "にち")])?.joined(), heard, "\(number.map(\.0)) 日")
                let isShort = heard.hasSuffix("か"), wrong = String(heard.dropLast(isShort ? 1 : 2)) + (isShort ? "にち" : "か")
                XCTAssertNil(split(wrong, number + [("日", isShort ? "にち" : "か")]), "\(number.map(\.0)) 日 : \(wrong)")
                if heard.contains("じゅう") { XCTAssertNil(split(heard.replacingOccurrences(of: "じゅう", with: "じゅっ"), number + [("日", "にち")]), "\(number.map(\.0)) 日 : じゅっ") }
                if isShort { for end in ["か", "にち"] { XCTAssertNil(split(ten + units[unit] + end, number + [("日", end)]), "\(number.map(\.0)) 日 : \(end)") } }
            }
        }
        XCTAssertEqual(split("じゅうよっか", [("十", "じゅう"), ("四", "よん"), ("日", "にち")]), ["じゅう", "よっ", "か"])
        XCTAssertNil(split("じゅうよんか", [("十", "じゅう"), ("四", "よん"), ("日", "か")]))
        XCTAssertNil(split("よっにん", [("四", "よん"), ("人", "にん")]))
        XCTAssertNil(split("よっひゃくえん", [("400", "400"), ("円", "えん")]))
        XCTAssertEqual(split("8か", [("8", "8"), ("日", "にち")]), ["8", "か"], "un chiffre laissé tel quel")
        XCTAssertNil(split("にん", [("四", "よん"), ("人", "にん")]), "un kanji se lit toujours")
        XCTAssertNil(split(String(repeating: "にほん", count: 40) + "ん", Array(repeating: ("日本", "にほん"), count: 40)), "une longue suite fautive se refuse aussitôt")
        XCTAssertEqual(ReadingCheck.rubies("①朝、②手を洗う。", reading: "あさ、てをあらう。")?.map(\.reading), ["あさ", "て", "あら"], "un numéro ne se lit pas")
        XCTAssertTrue(JoinedReadings.isKnown("依存", "いぞん"))
        func minutes(_ number: String, _ heard: String, _ next: Substring = "") -> String? { JoinedReadings.minutes(after: number, heard: heard, before: next) }
        XCTAssertEqual([minutes("5", "ぷん"), minutes("20", "ぶん"), minutes("8", "ふん"), minutes("8", "ぶん"), minutes("何", "ぷん")], ["ふん", "ぷん", "ふん", "ぷん", nil])
        XCTAssertEqual([minutes("3", "ぷん", "の1"), minutes("5", "ぶん", "の休憩")], ["ぶん", "ふん"], "une fraction, une durée")
        let sentence = "金曜日", noun = ["名詞", "普通名詞", "一般"]
        var words = SentenceWords(sentence, [token("金曜", "きんよう", noun, at: 0), token("日", "ひ", noun, at: 2)], rubies: [.init(start: 0, end: 3, reading: "きんようび")]), heard = HeardReadings()
        words.tell(&heard)
        words.settle(heard)
        XCTAssertEqual(words.rubies.map(\.reading), ["きんよう", "び"])
        XCTAssertFalse(words.isUnusual)
        // « 2、3日 », deux ou trois jours, n'est pas une date ; le 2 et le 3 du mois restent justes, une faute reste refusée.
        for (text, day, ending) in [("2、3日", "さん", "にち"), ("2～3日", "さん", "にち"), ("2、3日", "みっ", "か"), ("2、3日", "さん", nil), ("2日、3日", "みっ", "か")] {
            let at = text.utf16.count - 2, number = token("3", "さん", noun, at: at), last = token("日", "にち", noun, at: at + 1), heard = day + (ending ?? "か")
            let words = SentenceWords(text, [token("2", "に", noun, at: 0), number, last], rubies: [.init(start: 0, end: 1, reading: "に"), .init(start: at, end: at + 2, reading: heard)])
            XCTAssertEqual(words.rubies.map(\.reading), ["に", ending ?? heard], "\(text) \(heard) : un chiffre n'a pas de furigana")
        }
    }

    func testOneLetterApart() {
        XCTAssertTrue(SentenceWords.isOneLetterApart("しあい", "つしあい"))
        XCTAssertTrue(SentenceWords.isOneLetterApart("こうだい", "こうたい"))
        XCTAssertFalse(SentenceWords.isOneLetterApart("いえ", "うち"))
        XCTAssertFalse(SentenceWords.isOneLetterApart("か", "かかか"))
    }

    // MARK: - Tournure

    func testPatternVariants() {
        XCTAssertEqual(LessonPattern.variants("以上（は）"), ["以上は", "以上"])
        XCTAssertEqual(LessonPattern.variants("ようが / ようと"), ["ようが", "ようと"])
        XCTAssertEqual(LessonPattern.variants("何も〜ではない"), ["ではない"])
    }

    func testCardsOfALesson() {
        let link = LessonLink(GrammarBook.shared.points)
        let lesson = { StudyLesson(id: $0, number: 1, title: $0, reading: "", page: 0, meaning: "", forms: [], notes: []) }
        XCTAssertFalse(link.cards(for: lesson("わけにはいかない"), level: "N3").isEmpty)
        XCTAssertTrue(link.cards(for: lesson("ぴょんぴょん"), level: "N3").isEmpty)
        // Une particule de N5 n'explique pas une leçon de N1 du même nom.
        XCTAssertTrue(link.cards(for: lesson("に"), level: "N1").allSatisfy { ["N1", "N2"].contains($0.level) })
        // La tournure entière : « あまり〜ない » n'est pas « 〜あまり » (à force de).
        XCTAssertTrue(link.cards(for: lesson("あまり～ない"), level: "N2").isEmpty)
        XCTAssertFalse(link.cards(for: lesson("あまり"), level: "N2").isEmpty)
    }

    /// Une fiche au même titre n'explique la leçon que si elle est seule ou choisie : « のに » est « bien que » ou « pour ».
    func testCardThatExplainsALesson() throws {
        let points = GrammarBook.shared.points.filter { ["noni", "no-ni-usage"].contains($0.id) }
        var lesson = StudyLesson(id: "のに-2", number: 2, title: "のに", reading: "", page: 1, meaning: "in order to", forms: [], notes: []), book = Self.book(1)
        XCTAssertNil(StudyItem(lesson, of: book, points: points).explained)
        XCTAssertEqual(StudyItem(lesson, of: book, points: [points[0]]).explained, points[0])
        XCTAssertEqual(StudyItem(lesson, of: book, points: points).meaning, "in order to")
        lesson.card = "no-ni-usage"
        XCTAssertEqual(StudyItem(lesson, of: book, points: points).explained?.id, "no-ni-usage")
        lesson.card = ""
        XCTAssertNil(StudyItem(lesson, of: book, points: [points[0]]).explained)
        // Le sens du manuel traduit passe avant celui de la fiche.
        book.french = ["in order to": "pour"]
        XCTAssertEqual(StudyItem(lesson, of: book, points: points).meaning, "pour")
    }

    // MARK: - Phrases gardées

    static func book(_ count: Int, state: StudySentence.State = .sure, id: String = "livre") -> StudyBook {
        let sentences = (0..<count).map { StudySentence(id: "l#\($0 + 1)", lesson: "l", page: 1, ja: "犬\($0)", reading: "いぬ", translation: "dog", state: state) }
        return StudyBook(id: id, title: "T", level: "N2", layout: "x", version: StudyBook.readerVersion, hasWords: true, pages: [1: "a"],
                         lessons: [StudyLesson(id: "l", number: 1, title: "l", reading: "", page: 1, meaning: "m", forms: [], notes: [])], sentences: sentences)
    }

    func testReservedSentences() {
        XCTAssertEqual([3, 4, 6, 7, 20].map { Self.book($0).reserving(StudyChoices()).reserved.count }, [0, 1, 1, 2, 2])
        let book = Self.book(8), first = book.reserving(StudyChoices())
        XCTAssertEqual(book.reserving(first), first, "un choix fait ne change plus")
        XCTAssertTrue(first.reserved.isDisjoint(with: ["l#1", "l#2"]), "les deux premières présentent la tournure")
        XCTAssertEqual(Self.book(4).reserving(first).reserved, first.reserved, "la leçon perd des phrases, pas ses réservées")
        var rejected = first
        rejected.rejected = [first.reserved.sorted()[0]]
        var twice = book
        twice.sentences += book.sentences.map { StudySentence(id: "z" + $0.id, lesson: "z", page: 1, ja: $0.ja, reading: $0.reading, translation: $0.translation, state: .sure) }
        XCTAssertTrue(twice.reserving(StudyChoices()).reserved.isEmpty, "imprimée deux fois : elle resterait visible ailleurs")
        let next = book.reserving(rejected)
        XCTAssertEqual(next.reserved.count, 2)
        XCTAssertTrue(next.reserved.isDisjoint(with: next.rejected))
        XCTAssertTrue(Self.book(8, state: .plausible).reserving(StudyChoices()).reserved.isEmpty, "lecture inhabituelle : au cours seulement")
        XCTAssertTrue(Self.book(8, state: .doubtful).reserving(StudyChoices()).reserved.isEmpty)
    }

    func testChoicesFollowTheTextNotTheNumber() {
        func book(_ texts: [(String, String)]) -> StudyBook {
            StudyBook(id: "b", title: "T", level: "N2", layout: "x", version: 1, hasWords: true, pages: [:], lessons: [],
                      sentences: texts.map { StudySentence(id: $0.0, lesson: "l", page: 1, ja: $0.1, reading: "", translation: "", state: .sure) })
        }
        // Deux exemples portaient le numéro 3 ; à la relecture, le premier a repris son vrai numéro.
        let old = book([("l#3", "犬"), ("l#103", "猫"), ("l#4", "鳥が飛ぶ"), ("l#5", "直した")]), new = book([("l#2", "犬"), ("l#3", "猫"), ("l#4", "鳥が飛んだ"), ("l#5", "直しだ")])
        var choices = StudyChoices()
        choices.reserved = ["l#103", "l#4"]
        choices.approved = ["l#3", "l#4", "l#5"]
        choices.corrected = ["l#5": .init(original: "直しだ", ja: "直した", reading: "なおした")]
        let now = choices.following(old, to: new)
        XCTAssertEqual(now.reserved, ["l#3"], "la 4 a changé : ce n'est plus la phrase gardée")
        XCTAssertEqual(now.approved, ["l#2", "l#5"], "la 4 a changé : à revérifier")
        XCTAssertEqual(now.corrected, choices.corrected)
        let applied = ManualReader.applying(now, to: new, tokens: nil)
        XCTAssertEqual(applied.sentences.map(\.ja), ["犬", "猫", "鳥が飛んだ", "直した"], "la correction est remise")
        XCTAssertEqual(now.following(new, to: new), now, "une relecture sans changement ne change aucun choix")
        // La phrase a changé de leçon : son texte, unique dans le livre, la retrouve.
        let other = StudyBook(id: "b", title: "T", level: "N2", layout: "x", version: 1, hasWords: true, pages: [:], lessons: [],
                              sentences: [StudySentence(id: "m#1", lesson: "m", page: 1, ja: "猫", reading: "", translation: "", state: .sure)])
        XCTAssertEqual(choices.following(old, to: other).reserved, ["m#1"])
    }

    func testCourseNeverShowsReserved() {
        let book = Self.book(9), choices = book.reserving(StudyChoices())
        let course = Set(book.examSentences(choices, reserved: false).map(\.key)), exam = Set(book.examSentences(choices, reserved: true).map(\.key))
        XCTAssertEqual(exam.count, 2)
        XCTAssertEqual(course.count, 7)
        XCTAssertTrue(course.isDisjoint(with: exam))
    }

    // MARK: - Ce qui sort du cours

    func testReservedSentenceLeavesThePageText() throws {
        let book = try ManualReader.read(id: "livre", title: "Démo", pages: Self.pages, tokens: nil)
        var choices = StudyChoices()
        choices.reserved = ["つもりで#2", "つもりで#3"]
        let hidden = ReservedText(book, choices)
        XCTAssertEqual(hidden.fingerprint, ReservedText(book, choices).fingerprint)
        XCTAssertNotEqual(hidden.fingerprint, ReservedText(book, StudyChoices()).fingerprint, "une phrase gardée de plus : le texte à lire change")
        let third = hidden.hiding(in: Self.pages[3]!, page: 3), fourth = hidden.hiding(in: Self.pages[4]!, page: 4)
        // La 2 est un dialogue sur deux lignes : elles s'en vont toutes les deux, avec la lecture et la traduction.
        for gone in ["山へ行くの", "登るつもりで", "やまへいくの", "going to the mountain"] { XCTAssertFalse(third.contains(gone), gone) }
        for kept in ["走るつもりで靴", "くつをかった", "Often used", "# つもりで"] { XCTAssertTrue(third.contains(kept), kept) }
        XCTAssertFalse(fourth.contains("泊まる") || fourth.contains("とまる") || fourth.contains("brought my bags"))
        XCTAssertTrue(fourth.contains("泳ぐつもりで"))
        XCTAssertEqual(hidden.hiding(in: Self.pages[6]!, page: 6), Self.pages[6]!, "une autre page n'est pas touchée")
    }

    func testBookIsReadAgainOnlyWhenNeeded() throws {
        let book = try ManualReader.read(id: "livre", title: "Démo", pages: Self.pages, tokens: nil), now = ManualReader.fingerprints(Self.pages)
        XCTAssertTrue(book.isCurrent(pages: now, hasAnalyzer: false))
        XCTAssertFalse(book.isCurrent(pages: now, hasAnalyzer: true), "lu sans mots : à relire quand l'analyseur arrive")
        XCTAssertFalse(book.isCurrent(pages: now.merging([5: "x"]) { $1 }, hasAnalyzer: false))
    }

    func testIndexLinksWordsKanjiAndLessons() {
        func word(_ start: Int, _ end: Int, _ base: String, _ reading: String, kind: String = "名詞-普通名詞-一般", sure: Bool = true) -> StudyWord {
            StudyWord(start: start, end: end, tail: end, base: base, reading: reading, isSure: sure, kind: kind, form: "")
        }
        func sentence(_ id: String, _ lesson: String, _ ja: String, _ words: [StudyWord]) -> StudySentence {
            StudySentence(id: id, lesson: lesson, page: 1, ja: ja, reading: "", translation: "", state: .sure, words: words)
        }
        let book = StudyBook(id: "b", title: "T", level: "N2", layout: "x", version: 1, hasWords: true, pages: [:], lessons: [], sentences: [
            sentence("a#1", "a", "会社で給料を払った", [word(0, 2, "会社", "かいしゃ"), word(3, 5, "給料", "きゅうりょう"), word(6, 8, "払う", "はらっ", kind: "動詞-一般")]),
            sentence("b#1", "b", "会社の三人と山田", [word(0, 2, "会社", "かいしゃ"), word(3, 5, "三人", "さんにん", kind: "名詞-数詞"), word(6, 8, "山田", "やまだ", kind: "名詞-固有名詞-人名")]),
            sentence("b#2", "b", "秘密の試験", [word(0, 2, "秘密", "ひみつ")]), sentence("b#3", "b", "上手", [word(0, 2, "上手", "うわて", sure: false)]),
        ])
        var choices = StudyChoices()
        choices.reserved = ["b#2"]
        let index = StudyIndex([(book, choices)])
        XCTAssertEqual(index.words.map(\.base), ["会社", "給料", "払う"], "les plus croisés d'abord ; ni nombre, ni nom propre, ni lecture douteuse, ni phrase gardée")
        XCTAssertEqual(index.word("払う")?.reading, "はらう")
        XCTAssertEqual(index.word("会社")?.lessons, ["b/a", "b/b"])
        XCTAssertEqual(index.words(ofLesson: "b/a").map(\.base), ["会社", "給料", "払う"])
        XCTAssertEqual(index.kanji("会")?.lessons, ["b/a", "b/b"])
        XCTAssertEqual(index.kanji("料")?.words, ["給料"])
        XCTAssertNil(index.kanji("秘"))
    }

    func testConstructionWordsInFrench() {
        XCTAssertEqual(FormTerms.french("Verb (dictionary form)"), "verbe (forme du dictionnaire)")
        XCTAssertEqual(FormTerms.french("Verb ます (stem form)"), "verbe (radical ます)")
        // Barré dans le livre : ます tombe, い aussi.
        XCTAssertEqual(FormTerms.french("Verb ~~ます~~ (stem form)"), "verbe (radical ます)")
        XCTAssertEqual(FormTerms.french("い-adjective + ~~い~~くて"), "い-adjectif + ~~い~~くて")
        XCTAssertEqual(FormTerms.french("Verb (ない form)"), "verbe (forme en ない)")
        XCTAssertEqual(FormTerms.french("い-adjective (casual, non-past)"), "い-adjectif (forme neutre, non passé)")
        XCTAssertEqual(FormTerms.french("以上（は）"), "以上（は）")
    }

    func testCardKeepsItsLastExampleForTheExam() throws {
        for point in GrammarBook.shared.points { XCTAssertNil(point.reservedExample, "les fiches écrites pour l'app gardent tout") }
        let example = { (ja: String) in "{\"ja\":\"\(ja)\",\"fr\":\"x\",\"mark\":[0,2]}" }
        let json = "{\"id\":\"nj-demo\",\"title\":\"t\",\"level\":\"N3\",\"meaning\":\"m\",\"construction\":\"\",\"explanation\":\"\",\"trap\":\"\",\"close\":[],\"examples\":[\(example("一つ目")),\(example("二つ目")),\(example("三つ目"))],\"patterns\":[],\"avoided\":[]}"
        let point = try JSONDecoder().decode(GrammarPoint.self, from: Data(json.utf8))
        XCTAssertEqual(point.reservedExample?.ja, "三つ目")
        XCTAssertEqual(point.shownExamples.map(\.ja), ["一つ目", "二つ目"])
        XCTAssertEqual(point.examSentences(reserved: true, tokens: nil).map(\.key), ["fiche/nj-demo#3"])
        XCTAssertEqual(point.examSentences(reserved: false, tokens: nil).map(\.key), ["fiche/nj-demo#1", "fiche/nj-demo#2"])
    }

    // MARK: - Disque

    static func attempt(limit: Int? = nil) -> ExamAttempt {
        let sentence = ExamSentence(key: "k", book: nil, page: nil, lesson: "l", title: "l", meaning: "", level: "N2", ja: "犬だ", translation: "", rubies: [], mark: nil, words: [], cuts: [])
        return ExamAttempt(level: "N2", mode: .exam, limit: limit, questions: [ExamQuestion(part: .form, sentence: sentence, zone: 0..<1, choices: ["犬", "b", "c", "d"], answer: 0, order: [])])
    }

    private var work = URL(fileURLWithPath: "/")
    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("StudyKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: work) }

    func testRoundTrip() throws {
        let folder = StudyFolder(work.appendingPathComponent("base"))
        XCTAssertEqual(try folder.bookIds(), [])
        XCTAssertEqual(try folder.choices("absent"), StudyChoices())
        let book = try ManualReader.read(id: "livre", title: "Démo", pages: Self.pages, tokens: nil), choices = book.reserving(StudyChoices())
        try folder.save(book)
        try folder.save(choices, for: book.id)
        let read = try folder.book("livre")
        XCTAssertEqual(read.lessons, book.lessons)
        XCTAssertEqual(read.sentences, book.sentences)
        XCTAssertEqual(read.pages, book.pages)
        XCTAssertEqual(try folder.choices("livre"), choices)
        XCTAssertThrowsError(try folder.save(Self.book(1, id: "../sortie")))
        // Des choix illisibles ne deviennent pas des choix vides.
        try Data("{".utf8).write(to: work.appendingPathComponent("base/livres/livre/choix.json"))
        XCTAssertThrowsError(try folder.choices("livre"))
    }

    func testMoveKeepsChoices() throws {
        let folder = StudyFolder(work.appendingPathComponent("base"))
        var old = StudyChoices(), new = StudyChoices()
        old.rejected = ["l#1"]
        new.reserved = ["l#3"]
        try folder.save(Self.book(5, id: "ancien"))
        try folder.save(old, for: "ancien")
        try folder.save(Self.book(5, id: "nouveau"))
        try folder.save(new, for: "nouveau")
        var progress = StudyProgress()
        progress.lessons = ["ancien/l": .init(), "autre/l": .init()]
        progress.asked = ["ancien/l#3": Date(timeIntervalSince1970: 0)]
        progress.alsoRight = ["form:ancien/l#3": ["x"]]
        try folder.move(from: "ancien", to: "nouveau")
        let moved = progress.renaming("ancien", to: "nouveau")
        XCTAssertEqual(Set(moved.lessons.keys), ["nouveau/l", "autre/l"])
        XCTAssertEqual(Array(moved.asked.keys), ["nouveau/l#3"])
        XCTAssertEqual(moved.alsoRight, ["form:nouveau/l#3": ["x"]])
        XCTAssertEqual(try folder.bookIds(), ["nouveau"])
        XCTAssertEqual(try folder.choices("nouveau").rejected, ["l#1"])
        XCTAssertEqual(try folder.choices("nouveau").reserved, ["l#3"])
        try folder.move(from: "absent", to: "nouveau")
    }

    /// Un livre lu par l'app, dont des pages sont retirées : ce qu'il a donné ne bouge plus, et une page nouvelle s'y ajoute.
    func testRemovedPagesTakeNothingFromTheBase() throws {
        func lesson(_ id: String, _ page: Int, _ meaning: String) -> StudyLesson { StudyLesson(id: id, number: 1, title: "T", reading: "", page: page, meaning: meaning, forms: [], notes: []) }
        func sentence(_ id: String, _ page: Int, _ ja: String) -> StudySentence { StudySentence(id: id, lesson: id.hasPrefix("mot#") ? "T" : String(id.split(separator: "#")[0]), page: page, ja: ja, reading: "", translation: "", state: .sure) }
        func book(_ pages: [Int: String], _ lessons: [StudyLesson], _ sentences: [StudySentence], layout: String? = "x") -> StudyBook {
            StudyBook(id: "livre", title: "T", level: "N5", layout: layout, version: 1, hasWords: true, pages: pages, lessons: lessons, sentences: sentences)
        }
        // La leçon « b » continue sur la page « c » : sans la page « b », le lecteur donne sa suite à « a », et peut reprendre son nom.
        let whole = book([0: "a", 1: "b", 2: "c"], [lesson("T", 0, "a"), lesson("T-2", 1, "b")], [sentence("T#1", 0, "鳥"), sentence("T-2#1", 1, "猫"), sentence("T-2#2", 2, "虫")])
        let less = whole.renewed(by: book([0: "a", 1: "c"], [lesson("T", 0, "a")], [sentence("T#1", 0, "鳥"), sentence("T#2", 1, "虫")]), count: 2)
        XCTAssertEqual(less.sentences.map(\.id), ["T#1", "T-2#1", "T-2#2"])
        XCTAssertEqual(less.sentences.map(\.page), [0, -1, 1])
        XCTAssertEqual(less.lessons.map(\.meaning), ["a", "b"])
        // Une page nouvelle : sa leçon s'ajoute sous un nom libre, une seule fois.
        let more = book([0: "a", 1: "c", 2: "d"], [lesson("T", 0, "A"), lesson("T-2", 2, "d")], [sentence("T#1", 0, "鳥"), sentence("T#2", 1, "虫"), sentence("T-2#1", 2, "犬")])
        let grown = less.renewed(by: more, count: 3), dog = grown.lessons[2].id
        XCTAssertEqual(grown.sentences.map(\.id), ["T#1", "T-2#1", "T-2#2", dog + "#1"])
        XCTAssertFalse(["T", "T-2"].contains(dog))
        XCTAssertEqual(grown.lessons.map(\.meaning), ["a", "b", "d"])
        XCTAssertEqual(grown.renewed(by: more, count: 3).sentences, grown.sentences)
        // « a » est suivie d'une leçon partie : une page nouvelle sans titre peut être la suite de l'une ou de l'autre.
        XCTAssertEqual(less.renewed(by: book([0: "a", 1: "c", 2: "f"], more.lessons.dropLast(), more.sentences.dropLast() + [sentence("T#3", 2, "牛")]), count: 3).sentences, less.sentences)
        // « d » suit une leçon partie, et peut-être la précédait : même doute.
        var longer = more
        (longer.pages[3], longer.sentences) = ("e", more.sentences + [sentence("T-2#2", 3, "馬")])
        XCTAssertEqual(grown.renewed(by: longer, count: 4).sentences, grown.sentences)
        // Lue en même temps que le titre de « d », cette suite reste aussi douteuse ; la phrase de la page du titre, non.
        XCTAssertEqual(less.renewed(by: longer, count: 4).sentences, grown.sentences)
        // Deux titres découverts là d'un coup, ou l'un après l'autre : le second est aussi incertain que le premier.
        var two = more
        (two.pages[3], two.pages[4]) = ("g", "h")
        (two.lessons, two.sentences) = (more.lessons + [lesson("U", 3, "u")], more.sentences + [sentence("U#1", 3, "豚"), sentence("U#2", 4, "馬")])
        XCTAssertFalse(less.renewed(by: two, count: 5).sentences.contains { $0.ja == "馬" })
        XCTAssertFalse(grown.renewed(by: two, count: 5).sentences.contains { $0.ja == "馬" })
        XCTAssertTrue(grown.renewed(by: two, count: 5).sentences.contains { $0.ja == "豚" })
        // La page de « b » revient : chaque leçon garde le nom sous lequel son suivi est rangé.
        let full = grown.renewed(by: book([0: "a", 1: "b", 2: "c", 3: "d"], [lesson("T", 0, "a"), lesson("T-2", 1, "b"), lesson("T-3", 3, "d")], whole.sentences + [sentence("T-3#1", 3, "犬")]), count: 4)
        XCTAssertEqual(full.lessons.map(\.id), ["T", "T-2", dog])
        XCTAssertEqual(full.sentences.map(\.id), ["T#1", "T-2#1", "T-2#2", dog + "#1"])
        // Pas assez de pages pour reconnaître le manuel : la page nouvelle attend, et sa leçon arrive avec la suivante.
        let waiting = less.renewed(by: book([0: "a", 1: "c", 2: "d"], [], [], layout: nil), count: 3)
        XCTAssertFalse(waiting.isCurrent(pages: more.pages, hasAnalyzer: true))
        XCTAssertEqual(waiting.renewed(by: more, count: 3).lessons.map(\.meaning), ["a", "b", "d"])
        // L'analyseur arrive après le retrait : les phrases restées prennent leurs mots.
        var plain = whole, analysed = more
        plain.hasWords = false
        analysed.sentences[1].cuts = [0]
        analysed.sentences[0].cuts = [0]
        let later = plain.renewed(by: analysed, count: 3)
        XCTAssertEqual(later.sentences.first { $0.ja == "鳥" }?.cuts, [0])
        XCTAssertEqual(later.sentences.first { $0.ja == "虫" }?.cuts, [], "lue sous une autre leçon : sa tournure ne serait pas la bonne")
        XCTAssertFalse(later.hasWords, "il reste des phrases sans mots")
        XCTAssertTrue(ManualReader.applying(StudyChoices(), to: later, tokens: { _ in [] }, analysing: true).hasWords)
        // Une leçon découverte plus tard se range à sa place : la suite de la leçon d'après, partie ensuite, ne lui revient pas.
        let start = book([0: "a", 2: "c", 3: "z"], [lesson("A", 0, "a"), lesson("C", 2, "c"), lesson("Z", 3, "z")], [sentence("A#1", 0, "鳥"), sentence("C#1", 2, "猫"), sentence("Z#1", 3, "虫")])
        let without = start.renewed(by: book([0: "a", 2: "c"], start.lessons.dropLast(), start.sentences.dropLast()), count: 3)
        let found = without.renewed(by: book([0: "a", 1: "x", 2: "c"], [lesson("A", 0, "a"), lesson("X", 1, "x"), lesson("C", 2, "c")], [sentence("X#1", 1, "犬")]), count: 3)
        XCTAssertEqual(found.lessons.map(\.id), ["A", "X", "C", "Z"])
        // Sa suite, lue plus tard, la rejoint, sous un numéro libre ; une page déjà lue n'ajoute rien.
        func next(_ id: String, _ page: Int) -> [StudySentence] {
            found.renewed(by: book([0: "a", 1: "x", 2: "w", 3: "c"], [lesson("A", 0, "a"), lesson("X", 1, "x"), lesson("C", 3, "c")], [sentence("X#1", 1, "犬"), sentence(id, page, "馬")]), count: 4).sentences
        }
        XCTAssertEqual(next("X#2", 2).last?.id, "X#2")
        XCTAssertEqual(next("X#1", 2).last?.id, "X#101")
        XCTAssertEqual(next("X#9", 1).map(\.ja), found.sentences.map(\.ja))
        // « C » vient juste après une leçon partie, mais sa place est connue : sa suite est à elle.
        let middle = start.renewed(by: book([0: "a", 1: "z"], [lesson("A", 0, "a"), lesson("Z", 1, "z")], []), count: 2)
        XCTAssertEqual(middle.renewed(by: book([0: "a", 1: "z", 2: "zz"], [lesson("A", 0, "a"), lesson("Z", 1, "z")], [sentence("Z#2", 2, "馬")]), count: 3).sentences.last?.id, "Z#2")
        // Une page connue où un titre apparaît enfin n'ajoute rien, et ne dérange pas le rang des autres.
        let late = without.renewed(by: book([0: "a", 1: "k", 2: "x", 3: "c"], [lesson("A", 0, "a"), lesson("K", 1, "k"), lesson("X", 2, "x"), lesson("C", 3, "c")], []), count: 4)
        XCTAssertEqual(late.lessons.map(\.id), ["A", "K", "X", "C", "Z"])
        var known = without
        known.pages[1] = "k"
        XCTAssertEqual(known.renewed(by: book([0: "a", 1: "k", 2: "x", 3: "c"], late.lessons.dropLast(), []), count: 4).lessons.map(\.id), ["A", "X", "C", "Z"])
        // Une leçon découverte à côté d'une leçon partie, qui part quand l'autre revient : le rang de l'une et de l'autre est inconnu, et la
        // suite de la première n'est pas donnée à la leçon d'avant.
        // Une majuscule est une page de titre ; « w », la suite de X, et un point est une page pas encore lue.
        func pages(_ all: String) -> StudyBook {
            let read = all.enumerated().filter { $0.element != "." }
            let titles = read.filter(\.element.isUppercase).map { lesson("\($0.element)", $0.offset, "") }
            let examples = read.filter { "Xw".contains($0.element) }.map { page in
                sentence((titles.last { $0.page <= page.offset }?.id ?? "") + "#\(page.offset + 1)", page.offset, page.element == "X" ? "犬" : "馬")
            }
            return book(Dictionary(uniqueKeysWithValues: read.map { ($0.offset, "\($0.element)") }), titles, examples)
        }
        let mixed = pages("DAp.s.qBrC").renewed(by: pages("ApXs.qrC"), count: 8), back = mixed.renewed(by: pages("ApXs.qBrC"), count: 9)
        XCTAssertEqual(back.lessons.map(\.id), ["D", "A", "B", "X", "C"], "X est rangée après B, qui était partie : c'est faux, et l'app le sait")
        for from in [back, mixed] {
            let after = from.renewed(by: pages("ApswqBrC"), count: 8)
            XCTAssertEqual(after.sentences.map(\.ja), ["犬"])
            XCTAssertEqual(Set(after.lessons.filter { $0.page < 0 }.map(\.id)), ["D", "X"])
        }
        // Lu à moitié : la page retirée est au bord de ce qui a été lu, et la page qui prend sa place est lue ensuite.
        var half = pages("AB.."), rest = pages("AC.")
        (half.count, rest.count) = (4, 3)
        XCTAssertEqual(half.renewed(by: rest).lessons.map(\.id), ["A", "B", "C"])
        // Lue deux fois sur la même page, une phrase n'entre qu'une fois ; lue sans l'analyseur, elle attend ses mots.
        var twice = book([0: "a", 1: "x", 2: "w", 3: "c"], [lesson("A", 0, "a"), lesson("X", 1, "x"), lesson("C", 3, "c")], [sentence("X#1", 1, "犬"), sentence("X#2", 2, "馬"), sentence("X#102", 2, "馬")])
        twice.hasWords = false
        XCTAssertEqual(found.renewed(by: twice, count: 4).sentences.filter { $0.ja == "馬" }.count, 1)
        XCTAssertFalse(found.renewed(by: twice, count: 4).hasWords)
        let last = found.renewed(by: book([0: "a", 1: "x", 2: "y"], [lesson("A", 0, "a"), lesson("X", 1, "x")], [sentence("X#1", 1, "犬"), sentence("X#2", 2, "馬")]), count: 3)
        XCTAssertEqual(Set(last.sentences.map(\.ja)), ["鳥", "猫", "虫", "犬"])
        // Le reste n'est plus reconnu comme un manuel : rien ne part. La page revient : la relecture suffit.
        XCTAssertEqual(whole.renewed(by: book([0: "a", 1: "c"], [], [], layout: nil), count: 2).sentences.count, 3)
        XCTAssertEqual(less.renewed(by: whole, count: 3).sentences, whole.sentences)
        // Un livre de mots : deux mots illustrés par la même phrase restent deux.
        func entry(_ id: String, _ page: Int) throws -> StudyEntry {
            try JSONDecoder().decode(StudyEntry.self, from: Data(#"{"id":"\#(id)","page":\#(page),"lesson":"T","word":"\#(id)","base":"\#(id)","reading":"","kind":"","meaning":"","isSure":true}"#.utf8))
        }
        var words = book([0: "a", 1: "b"], [lesson("T", 0, "")], [sentence("mot#1", 0, "鳥"), sentence("mot#2", 1, "鳥")], layout: VocabularyPages.name), left = words
        words.entries = [try entry("1", 0), try entry("2", 1)]
        (left.pages, left.entries, left.sentences) = ([0: "b", 1: "e"], [try entry("2", 0), try entry("3", 1)], [sentence("mot#2", 0, "鳥"), sentence("mot#3", 1, "犬")])
        let kept = words.renewed(by: left, count: 2)
        XCTAssertEqual(kept.entries.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(kept.sentences.map(\.id), ["mot#1", "mot#2", "mot#3"])
        XCTAssertEqual(kept.lessons.count, 1)
    }

    /// Le même livre, lu autrement des deux côtés : un choix va à la phrase choisie, jamais à celle qui porte son numéro ici.
    func testImportedChoicesFollowTheText() throws {
        func book(_ texts: [String]) -> StudyBook {
            StudyBook(id: "livre", title: "T", level: "N5", layout: "x", version: 1, hasWords: true, pages: [0: "a"], lessons: [],
                      sentences: texts.enumerated().map { StudySentence(id: "l#\($0.offset + 1)", lesson: "l", page: 0, ja: $0.element, reading: "", translation: "", state: .plausible) })
        }
        let mine = StudyFolder(work.appendingPathComponent("a")), other = StudyFolder(work.appendingPathComponent("b"))
        try mine.save(book(["猫", "犬"]))
        try other.save(book(["鳥", "猫", "虫"]))
        var choices = StudyChoices()
        choices.approved = ["l#1", "l#2"]
        try mine.save(choices, for: "livre")
        let zip = work.appendingPathComponent("base.zip"), folder = work.appendingPathComponent("w")
        try mine.export(to: zip)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(try other.add(contentsOf: zip, work: folder).merged, 1)
        XCTAssertEqual(try other.choices("livre").approved, ["l#2"])
    }

    /// Un livre contrôlé sur le Mac remplace la lecture de l'app, garde les choix faits ici, et ne se relit plus.
    func testControlledBookReplacesTheReading() throws {
        func book(_ texts: [String], control: Int = 0) -> StudyBook {
            StudyBook(id: "livre", title: "T", level: "N5", layout: "x", version: control > 0 ? 0 : StudyBook.readerVersion, hasWords: true, pages: [0: "a", 1: "b"], lessons: [],
                      sentences: texts.enumerated().map { StudySentence(id: "l#\($0.offset + 1)", lesson: "l", page: 1, ja: $0.element, reading: "", translation: "", state: .sure) }, control: control)
        }
        let mac = StudyFolder(work.appendingPathComponent("a")), pad = StudyFolder(work.appendingPathComponent("b"))
        var (theirs, mine) = (book(["鳥", "猫", "虫"], control: 1), book(["猫", "大"]))
        (theirs.pageState, mine.pageState) = ("là-bas", "ici")
        try mac.save(theirs)
        try pad.save(mine)
        var choices = StudyChoices()
        choices.approved = ["l#1"]
        try pad.save(choices, for: "livre")
        let zip = work.appendingPathComponent("base.zip"), folder = work.appendingPathComponent("w")
        try mac.export(to: zip)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(try pad.add(contentsOf: zip, work: folder).merged, 1)
        let now = try pad.book("livre")
        XCTAssertEqual(now.sentences.map(\.ja), ["鳥", "猫", "虫"])
        XCTAssertEqual(now.pageState, "ici", "ses pages suivent le document d'ici")
        XCTAssertEqual(try pad.choices("livre").approved, ["l#2"], "le choix suit sa phrase")
        // La base refaite écarte une phrase validée ici : fautive, elle s'en va. Une base pas mieux contrôlée ne défait pas ce choix.
        for (control, rejected) in [(1, Set<String>()), (2, ["l#2"])] {
            var faulty = StudyChoices()
            faulty.rejected = ["l#2"]
            try mac.save(book(["鳥", "猫", "虫"], control: control), faulty)
            let zip = work.appendingPathComponent("base\(control).zip"), folder = work.appendingPathComponent("w\(control)")
            try mac.export(to: zip)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try pad.add(contentsOf: zip, work: folder)
            XCTAssertEqual(try pad.choices("livre").rejected, rejected, "contrôle \(control)")
            XCTAssertEqual(try pad.choices("livre").approved, rejected.isEmpty ? ["l#2"] : [])
        }
        // Réparée ici, elle n'est plus fautive : elle reste. La réparation venue de la base elle-même ne la protège pas.
        let fix = StudyChoices.Correction(original: "虫", ja: "虫だ", reading: "むしだ")
        for (theirs, rejected) in [([:], Set<String>()), (["l#3": fix], ["l#3"])] {
            var mine = StudyChoices(), other = StudyChoices()
            mine.corrected = ["l#3": fix]
            (other.rejected, other.corrected) = (["l#3"], theirs)
            mine.merge(other, isChecked: true)
            XCTAssertEqual(mine.rejected, rejected)
        }
        try mac.save(book(["鳥", "猫", "虫"], control: 1), StudyChoices())
        XCTAssertTrue(now.isCurrent(pages: [0: "a", 1: "b"], hasAnalyzer: true))
        XCTAssertFalse(book(["猫"]).isCurrent(pages: [0: "b"], hasAnalyzer: true))
        XCTAssertEqual(now.following(pages: [0: "z", 1: "a", 2: "b"]).sentences[0].page, 2, "une page ajoutée devant décale le livre")
        XCTAssertEqual(now.following(pages: [0: "a", 1: "relue"]).sentences.map(\.page), [1, 1, 1], "une page relue reste à sa place")
        var long = now
        long.pages = [0: "a", 1: "b", 2: "c"]
        long.sentences[0].page = 2
        XCTAssertEqual(long.following(pages: [0: "a", 1: "c"]).sentences.map(\.page), [1, -1, -1], "une page retirée laisse ses phrases à la base")
        long.sentences[1].page = 2
        XCTAssertEqual(long.following(pages: [0: "a", 1: "b"], count: 2).sentences.map(\.page), [-1, -1, 1], "la dernière page aussi")
        XCTAssertEqual(long.following(pages: [0: "a", 1: "b"]).sentences.map(\.page), [2, 2, 1], "une page dont la lecture manque garde ses phrases")
        // Lu à moitié : la dernière page lue est retirée, et la suivante, pas encore lue, prend sa place.
        long.count = 6
        XCTAssertEqual(long.following(pages: [0: "a", 1: "b"], count: 5).sentences.map(\.page), [-1, -1, 1])
        XCTAssertEqual(long.following(pages: [0: "a", 1: "b", 2: "d"], count: 5).sentences.map(\.page), [-1, -1, 1])
        XCTAssertEqual(long.following(pages: [0: "a", 1: "b", 2: "relue"], count: 6).sentences.map(\.page), [2, 2, 1])
        XCTAssertEqual(long.following(pages: [0: "a", 1: "relue", 2: "c"], count: 6).sentences.map(\.page), [2, 2, 1])
        XCTAssertEqual(long.following(pages: [0: "a", 1: "relue", 2: "ajoutée", 3: "c"], count: 7).sentences.map(\.page), [3, 3, 1])
        XCTAssertEqual(long.following(pages: [0: "a", 1: "b", 2: "c"], count: 5).count, 5)
        // Deux pages au même texte : un intercalaire retiré puis remis entre elles, puis l'une des deux.
        var twins = long
        (twins.pages, twins.count) = ([0: "a", 1: "b", 2: "i", 3: "c", 4: "d", 5: "b", 6: "e"], 7)
        for (index, page) in [1, 5, 3].enumerated() { twins.sentences[index].page = page }
        let cut = twins.following(pages: [0: "a", 1: "b", 2: "c", 3: "d", 4: "b", 5: "e"], count: 6)
        XCTAssertEqual(cut.sentences.map(\.page), [1, 4, 2])
        XCTAssertEqual(cut.following(pages: twins.pages, count: 7).sentences.map(\.page), [1, 5, 3])
        let single = twins.following(pages: [0: "a", 1: "i", 2: "c", 3: "d", 4: "b", 5: "e"], count: 6)
        XCTAssertEqual(single.sentences.map(\.page), [-1, 4, 2])
        XCTAssertEqual(single.following(pages: twins.pages, count: 7).sentences.map(\.page), [1, 5, 3])
        // Un scan en double retiré : l'autre garde son lien, et le doublon retrouve le sien en revenant.
        (twins.pages, twins.count) = ([0: "a", 1: "b", 2: "b", 3: "c"], 4)
        for (index, page) in [1, 2, 3].enumerated() { twins.sentences[index].page = page }
        let once = twins.following(pages: [0: "a", 1: "b", 2: "c"], count: 3)
        XCTAssertEqual(Set(once.sentences.map(\.page)), [1, -1, 2])
        XCTAssertEqual(Set(once.following(pages: twins.pages, count: 4).sentences.map(\.page)), [1, 2, 3])
        XCTAssertEqual(once.following(pages: twins.pages, count: 4).pages, twins.pages)
        let neither = twins.following(pages: [0: "a", 1: "c"], count: 2)
        XCTAssertEqual(neither.sentences.map(\.page), [-1, -2, 1])
        XCTAssertEqual(Set(neither.following(pages: twins.pages, count: 4).sentences.map(\.page)), [1, 2, 3])
        // Des pages rangées autrement gardent leurs phrases.
        XCTAssertEqual(long.following(pages: [0: "c", 1: "a", 2: "b"], count: 6).sentences.map(\.page), [0, 0, 2])
        var copy = long
        copy.id = "copie"
        (copy.pageState, copy.isPartial, copy.removedIds) = ("état", true, [-1: "B"])
        try mac.save(copy)
        XCTAssertEqual(try mac.book("copie").count, 6)
        XCTAssertEqual(try mac.book("copie").pageState, "état")
        XCTAssertEqual(try mac.book("copie").removedIds, [-1: "B"])
        XCTAssertEqual(try mac.book("copie").isPartial, true)
        // Un autre document a pris sa place : l'état des pages de l'ancien ne dit plus rien.
        try mac.move(from: "copie", to: "remplace")
        XCTAssertNil(try mac.book("remplace").pageState)
        try mac.remove("remplace")
        // L'app dit où sont passées les pages : la 2 est partie, la 1 attend sa lecture et garde son empreinte.
        let turned = long.following(pages: [1: "c"], ids: (["A", "B", "C"], ["A", "C"]))
        XCTAssertEqual(turned.sentences.map(\.page), [1, 1, -1])
        XCTAssertEqual(turned.pages, [0: "a", 1: "c", -1: "b"])
        XCTAssertEqual(turned.removedIds, [-1: "B"])
        // Une autre page au même texte, ajoutée ou lue seulement maintenant, n'est pas la page partie : seule la vraie la reprend.
        for ids in [(["A", "C"], ["A", "C", "D"]), (["A", "C", "D"], ["A", "C", "D"])] {
            let other = turned.following(pages: [1: "c", 2: "b"], ids: ids)
            XCTAssertEqual(other.sentences.map(\.page), [1, 1, -1])
            XCTAssertEqual(other.removedIds, [-1: "B"])
            XCTAssertEqual(other.following(pages: [2: "c", 3: "b", 1: "b"], ids: (["A", "C", "D"], ["A", "B", "C", "D"])).sentences.map(\.page), [2, 2, 1])
        }
        // Partie avant que l'app ne note les identifiants : son texte la retrouve, sauf s'il en désigne deux, ou une page déjà là.
        var older = turned
        older.removedIds = nil
        XCTAssertEqual(older.following(pages: [1: "c", 2: "b"], ids: (["A", "C", "D"], ["A", "C", "D"])).sentences.map(\.page), [1, 1, -1])
        XCTAssertEqual(older.following(pages: [2: "c", 1: "b"], ids: (["A", "C"], ["A", "B", "C"])).sentences.map(\.page), [2, 2, 1])
        XCTAssertEqual(older.following(pages: [2: "c", 1: "b", 3: "b"], ids: (["A", "C"], ["A", "B", "C", "D"])).sentences.map(\.page), [2, 2, -1])
        // Une page sans empreinte garde aussi ses phrases à leur place.
        var bare = long
        bare.pages[2] = nil
        XCTAssertEqual(bare.following(pages: [0: "a", 1: "b"], ids: (["A", "B", "C"], ["A", "B", "C"])).sentences.map(\.page), [2, 2, 1])
        long.count = nil
        // Deux changements de suite n'y touchent plus ; l'examen pose toujours la phrase, sans lien vers sa page.
        long.lessons = [StudyLesson(id: "l", number: 1, title: "T", reading: "", page: 2, meaning: "", forms: [], notes: [])]
        long.entries = [try JSONDecoder().decode(StudyEntry.self, from: Data(#"{"id":"1","page":2,"lesson":"l","word":"猫","base":"猫","reading":"ねこ","kind":"","meaning":"","isSure":true}"#.utf8))]
        let less = long.following(pages: [0: "a", 1: "b"], count: 2)
        XCTAssertEqual([less.lessons[0].page, less.entries[0].page], [-1, -1])
        let later = less.following(pages: [0: "z", 1: "a", 3: "b"])
        XCTAssertEqual(later.sentences.map(\.page), [-1, -1, 3])
        XCTAssertTrue(later.isCurrent(pages: [0: "z", 1: "a", 3: "b"], hasAnalyzer: true))
        // Une autre page retirée ensuite ne se confond pas avec la première ; remises, les deux reprennent leur place.
        let none = later.following(pages: [0: "z", 1: "a"], count: 2)
        XCTAssertEqual(none.sentences.map(\.page), [-1, -1, -2])
        XCTAssertEqual(none.following(pages: [0: "a", 1: "b", 2: "c"]).sentences.map(\.page), [2, 2, 1])
        XCTAssertEqual(none.following(pages: [0: "a", 1: "b", 2: "c"]).pages, long.pages)
        // Un déplacement garde aussi la version contrôlée, même si l'app a déjà lu le nouveau document.
        try mac.save(StudyBook(id: "autre", title: "T", level: "N5", layout: "x", version: StudyBook.readerVersion, hasWords: true, pages: [0: "z", 1: "a", 2: "b"], lessons: [], sentences: []))
        try mac.move(from: "livre", to: "autre")
        XCTAssertEqual(try mac.bookIds(), ["autre"])
        XCTAssertEqual(try mac.book("autre").control, 1)
        XCTAssertEqual(try mac.book("autre").sentences.map(\.page), [2, 2, 2])
    }

    /// Un livre s'écrit à côté, puis prend la place de l'ancien : un reste d'écriture interrompue ne compte pas et ne gêne pas la suivante.
    func testUnfinishedWriteLeavesTheOldBook() throws {
        let mine = StudyFolder(work.appendingPathComponent("a")), other = StudyFolder(work.appendingPathComponent("b"))
        var choices = StudyChoices()
        choices.rejected = ["l#4"]
        var whole = Self.book(5)
        whole.pageState = "là-bas"
        try mine.save(whole, choices)
        let zip = work.appendingPathComponent("base.zip"), out = work.appendingPathComponent("w")
        try mine.export(to: zip)
        let half = other.root.appendingPathComponent("livres/.en-cours-livre", isDirectory: true)
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: half.appendingPathComponent("livre.json"))
        XCTAssertEqual(try other.bookIds(), [])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        XCTAssertEqual(try other.add(contentsOf: zip, work: out).added, 1)
        XCTAssertEqual(try other.book("livre").sentences.count, 5)
        XCTAssertNil(try other.book("livre").pageState, "l'état des pages est celui de l'autre appareil")
        XCTAssertEqual(try other.choices("livre").rejected, ["l#4"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: half.path))
        // Le livre récrit garde les choix et le français déjà là.
        try other.save(french: ["a": "b"], for: "livre")
        try other.save(Self.book(6))
        XCTAssertEqual(try other.choices("livre").rejected, ["l#4"])
        XCTAssertEqual(try other.book("livre").french, ["a": "b"])
    }

    /// Un fichier abîmé ne bloque ni l'import qui le répare, ni la relecture du manuel ; il est gardé à côté.
    func testDamagedBaseIsRepairedByTheExportedOne() throws {
        var choices = StudyChoices(), progress = StudyProgress()
        choices.rejected = ["l#4"]
        progress.lessons["a"] = .init()
        for (step, name) in ["suivi.json", "livres/livre/phrases.jsonl", "livres/livre/choix.json"].enumerated() {
            let pad = StudyFolder(work.appendingPathComponent("pad\(step)")), zip = work.appendingPathComponent("\(step).zip"), out = work.appendingPathComponent("out\(step)")
            try pad.save(Self.book(5), choices)
            try pad.save(progress)
            try pad.export(to: zip)
            try pad.save(french: ["a": "traduit ici"], for: "livre")
            try Data("{".utf8).write(to: pad.root.appendingPathComponent(name))
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var failures = 0
            let added = try pad.add(contentsOf: zip, work: out) { _ in failures += 1 }
            XCTAssertEqual([added.merged, failures], [1, step == 0 ? 1 : 0], name)
            XCTAssertEqual(added.progress, progress)
            XCTAssertEqual(try pad.book("livre").sentences.count, 5, name)
            XCTAssertEqual(try pad.choices("livre").rejected, ["l#4"], name)
            XCTAssertEqual(try pad.french("livre"), ["a": "traduit ici"], name)
            XCTAssertEqual(try pad.bookIds(), ["livre"])
            let kept = try FileManager.default.contentsOfDirectory(atPath: (step == 0 ? pad.root : pad.root.appendingPathComponent("livres")).path).filter { $0.contains("illisible") }
            XCTAssertEqual(kept.count, 1, name)
        }
        let folder = StudyFolder(work.appendingPathComponent("relu"))
        try folder.save(Self.book(5), choices)
        XCTAssertEqual(try folder.remains(of: "livre").choices.rejected, ["l#4"])
        XCTAssertEqual(try folder.bookIds(), ["livre"], "un livre sain reste en place")
        try Data("{".utf8).write(to: folder.root.appendingPathComponent("livres/livre/livre.json"))
        let kept = try folder.remains(of: "livre")
        XCTAssertEqual(kept.choices.rejected, ["l#4"], "ses choix se lisent encore")
        XCTAssertTrue(kept.isDamaged)
        XCTAssertNil(try folder.intact("livre"))
        try folder.save(Self.book(6), kept.choices, isRepair: true)
        XCTAssertEqual(try folder.intact("livre")?.book.sentences.count, 6)
        XCTAssertEqual(try folder.choices("livre").rejected, ["l#4"])
        XCTAssertEqual(try folder.remains(of: "absent").isDamaged, false)
        // Sans `pages.json`, ce n'est plus un livre, mais ses choix restent quelque part.
        try FileManager.default.removeItem(at: folder.root.appendingPathComponent("livres/livre/pages.json"))
        var other = Self.book(5)
        other.id = "autre"
        try folder.save(other)
        try folder.move(from: "autre", to: "livre")
        XCTAssertEqual(try folder.bookIds(), ["livre"])
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.root.appendingPathComponent("livres").path).filter { $0.hasPrefix("illisible.livre.") }
        XCTAssertEqual(aside.count, 2, "deux dossiers abîmés, deux gardés")
        for name in aside { XCTAssertTrue(FileManager.default.fileExists(atPath: folder.root.appendingPathComponent("livres/\(name)/choix.json").path)) }
    }

    /// Une phrase douteuse corrigée ailleurs arrive corrigée : son approbation ne vaut pas pour le texte mal lu.
    func testImportedCorrectionComesWithItsText() throws {
        let mac = StudyFolder(work.appendingPathComponent("a")), pad = StudyFolder(work.appendingPathComponent("b"))
        var fixed = Self.book(3), choices = StudyChoices()
        let read = fixed.sentences[0].ja
        fixed.sentences[0].ja = "corrigée"
        choices.approved = ["l#1"]
        choices.corrected = ["l#1": .init(original: read, ja: "corrigée", reading: "")]
        try mac.save(fixed, choices)
        try pad.save(Self.book(3))
        let zip = work.appendingPathComponent("base.zip"), folder = work.appendingPathComponent("w")
        try mac.export(to: zip)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try pad.add(contentsOf: zip, work: folder, correcting: { ManualReader.applying($1, to: $0, tokens: nil) })
        XCTAssertEqual(try pad.book("livre").sentences[0].ja, "corrigée")
        XCTAssertEqual(try pad.choices("livre").approved, ["l#1"])
        // Déjà juste dans un livre contrôlé : rien à corriger, l'approbation reste.
        XCTAssertEqual(choices.following(Self.book(3), to: fixed).approved, ["l#1"])
    }

    /// L'app arrêtée avant ou pendant un déplacement : il est repris, dans l'ordre, et ne laisse rien derrière.
    func testNotedMovesAreFinishedLater() throws {
        let folder = StudyFolder(work.appendingPathComponent("base"))
        XCTAssertNil(try folder.nextMove())
        var choices = StudyChoices()
        choices.rejected = ["l#1"]
        try folder.save(Self.book(5, id: "a"), choices)
        try folder.note(.init(from: "a", to: "b"))
        try folder.note(.init(from: "b", to: "c"))
        // Arrêtée après le livre, avant de l'oublier : refait, il ne change rien.
        try folder.move(from: "a", to: "b")
        let later = StudyFolder(folder.root)
        while let move = try later.nextMove() {
            try later.move(from: move.old, to: move.new)
            try later.forgetMove()
        }
        XCTAssertEqual(try folder.bookIds(), ["c"])
        XCTAssertEqual(try folder.choices("c").rejected, ["l#1"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.root.appendingPathComponent("deplacements.json").path))
    }

    func testReserveIsNeverASeenOrDoubledSentence() {
        var book = Self.book(8), choices = StudyChoices()
        choices.corrected = ["l#5": .init(original: "x", ja: "犬4", reading: "")]
        choices.reserved = ["l#5", "l#6", "l#7", "l#8"]
        book.sentences[6].ja = book.sentences[0].ja
        book.sentences[7].state = .incomplete
        let now = book.reserving(choices)
        XCTAssertTrue(now.reserved.isDisjoint(with: ["l#5", "l#7"]), "corrigée à la main, ou imprimée deux fois")
        XCTAssertEqual(now.reserved.filter { id in book.sentences.contains { $0.id == id && book.isExamReady($0, now) } }.count, 2, "une phrase douteuse ne compte pas")
    }

    func testRenamingMergesBothFollowUps() {
        var progress = StudyProgress(), seen = StudyProgress.Lesson(), known = StudyProgress.Lesson()
        (seen.best, seen.outOf, known.known) = (4, 5, true)
        progress.lessons = ["a/l": seen, "b/l": known]
        progress.asked = ["a/l#1": Date(timeIntervalSince1970: 5), "b/l#1": Date(timeIntervalSince1970: 9)]
        let now = progress.renaming("a", to: "b")
        XCTAssertEqual(now.lessons["b/l"]?.best, 4)
        XCTAssertEqual(now.lessons["b/l"]?.known, true)
        XCTAssertEqual(now.asked, ["b/l#1": Date(timeIntervalSince1970: 9)])
    }

    func testMoveNeverErasesTheSameFolder() throws {
        let folder = StudyFolder(work.appendingPathComponent("base"))
        try folder.save(Self.book(5, id: "livre"))
        try folder.move(from: "Livre", to: "livre")
        XCTAssertEqual(try folder.book("livre").sentences.count, 5)
    }

    func testDamagedKitIsRefused() throws {
        let folder = StudyFolder(work.appendingPathComponent("base"))
        var book = Self.book(5)
        book.sentences[0].mark = 0..<9
        try folder.save(book)
        XCTAssertThrowsError(try folder.book("livre"))
        let sentence = ExamSentence(key: "k", book: nil, page: nil, lesson: "l", title: "l", meaning: "", level: "N2", ja: "犬", translation: "", rubies: [], mark: nil, words: [], cuts: [])
        try folder.saveDraft(ExamAttempt(level: "N2", mode: .exam, limit: nil, questions: [ExamQuestion(part: .form, sentence: sentence, zone: 0..<3, choices: ["a", "b", "c", "d"], answer: 0, order: [])]))
        XCTAssertThrowsError(try folder.draft())
    }

    func testExportThenImportAddsNothingTwice() throws {
        let mine = StudyFolder(work.appendingPathComponent("a")), other = StudyFolder(work.appendingPathComponent("b"))
        try mine.save(Self.book(5))
        var choices = StudyChoices()
        choices.rejected = ["l#2"]
        try mine.save(choices, for: "livre")
        try mine.save(Self.attempt())
        var progress = StudyProgress()
        progress.lessons["livre/l"] = .init()
        progress.lessons["livre/l"]?.known = true
        try mine.save(progress)
        let zip = work.appendingPathComponent("base.zip")
        try mine.export(to: zip)

        func add(_ name: String) throws -> StudyFolder.Imported {
            let folder = work.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try other.add(contentsOf: zip, work: folder)
        }
        XCTAssertEqual(try add("w1"), .init(added: 1, merged: 0, exams: 1, progress: progress))
        XCTAssertEqual(try add("w2"), .init(added: 0, merged: 1, exams: 0, progress: progress))
        XCTAssertEqual(try other.bookIds(), ["livre"])
        XCTAssertEqual(try other.choices("livre").rejected, ["l#2"])
        XCTAssertEqual(try other.attempts().count, 1)
        // Le suivi, c'est l'app qui le réunit au sien : ici, rien n'est écrit.
        XCTAssertEqual(try other.progress(), StudyProgress())
    }

    /// Un examen illisible de l'archive est laissé de côté, et compté : le bilan de l'import le dit.
    func testImportCountsTheExamsItCannotRead() throws {
        let mine = StudyFolder(work.appendingPathComponent("a")), other = StudyFolder(work.appendingPathComponent("b"))
        try mine.save(Self.book(5))
        try mine.save(Self.attempt())
        try Data("{".utf8).write(to: work.appendingPathComponent("a/examens/abime.json"))
        let zip = work.appendingPathComponent("base.zip"), folder = work.appendingPathComponent("w")
        try mine.export(to: zip)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var reported = 0
        let added = try other.add(contentsOf: zip, work: folder) { _ in reported += 1 }
        XCTAssertEqual([added.added, added.exams, added.unread, reported], [1, 1, 1, 1])
    }

    /// La base livrée se propose, s'installe, puis ne se propose plus ; un livre mieux contrôlé la repropose, un livre retiré la complète.
    func testBundledBaseIsOfferedUntilItIsHere() throws {
        let mac = StudyFolder(work.appendingPathComponent("a")), pad = StudyFolder(work.appendingPathComponent("b"))
        func card(_ control: Int) -> BundledBase { BundledBase(manuals: ["livre", "autre"].map { .init(id: $0, title: "T", level: "N5", control: control) }) }
        for id in ["livre", "autre"] {
            var book = Self.book(3)
            (book.id, book.control) = (id, 2)
            try mac.save(book)
        }
        func books() throws -> [StudyBook] { try pad.bookIds().map { try pad.book($0) } }
        XCTAssertEqual(card(2).state(of: try books()), .new)
        try pad.save(Self.book(3)) // lu sur l'iPad, jamais contrôlé
        XCTAssertEqual(card(2).state(of: try books()), .new)
        let zip = work.appendingPathComponent("base.zip"), folder = work.appendingPathComponent("w")
        try mac.export(to: zip)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try pad.add(contentsOf: zip, work: folder)
        XCTAssertEqual(card(2).state(of: try books()), .installed)
        XCTAssertEqual(card(3).state(of: try books()), .newer)
        XCTAssertEqual(card(1).state(of: try books()), .installed) // une app plus ancienne ne propose pas de revenir en arrière
        try pad.remove("autre")
        XCTAssertEqual(card(2).state(of: try books()), .partial)
    }

    func testImportRefusesPathsThatEscape() throws {
        let zip = work.appendingPathComponent("piege.zip"), data = Data("x".utf8)
        let archive = try Archive(url: zip, accessMode: .create)
        try archive.addEntry(with: "../dehors.txt", type: .file, uncompressedSize: Int64(data.count)) { _, _ in data }
        let folder = StudyFolder(work.appendingPathComponent("base")), out = work.appendingPathComponent("w")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        XCTAssertThrowsError(try folder.add(contentsOf: zip, work: out))
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.appendingPathComponent("dehors.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.appendingPathComponent("base").path))
    }

    func testDraftIsNotAnAttempt() throws {
        let folder = StudyFolder(work.appendingPathComponent("base"))
        XCTAssertNil(try folder.draft())
        try folder.saveDraft(Self.attempt(limit: 60))
        XCTAssertEqual(try folder.attempts().count, 0)
        XCTAssertEqual(try folder.draft()?.limit, 60)
        try folder.saveDraft(nil)
        XCTAssertNil(try folder.draft())
        try folder.saveDraft(nil)
    }
}

/// Livres de mots numérotés. Pages inventées, sur le modèle de ce que l'IA rend.
final class VocabularyPagesTests: XCTestCase {
    private func read(_ text: String) -> [VocabularyPages.Draft] { VocabularyPages.read([(0, "| 1 | exemple |"), (3, text)]).entries }

    func testRowsOfATable() {
        let entries = read("""
        Section 2

        本
        ほん

        Books / Sách

        <table><tr><td>1</td><td>本だな\\nほん</td><td>本だなは 白いです。\\nほん しろ</td></tr><tr><td>名</td><td>bookshelf\\ntủ sách</td><td>The bookshelf is white.\\nTủ sách màu trắng.</td></tr><tr><td colspan="3">絵本 picture book / truyện tranh・辞典 dictionary / từ điển</td></tr><tr><td>2 読む</td><td>A「読みますか。」B「はい。」よ</td></tr><tr><td>to readđọc</td><td>A: Will you read it? / B: Yes.A: Bạn có đọc không?</td></tr></table>
        """)
        XCTAssertEqual(entries.map { "\($0.number)/\($0.rank) \($0.word)" }, ["1/0 本だな", "1/1 絵本", "1/2 辞典", "2/0 読む"])
        XCTAssertEqual([entries[0].kind, entries[0].furigana, entries[0].meaning, entries[0].ja, entries[0].sentenceFurigana, entries[0].translation],
                       ["名", "ほん", "bookshelf", "本だなは 白いです。", "ほん しろ", "The bookshelf is white."])
        XCTAssertEqual([entries[1].meaning, entries[3].meaning, entries[3].ja, entries[3].sentenceFurigana, entries[3].translation],
                       ["picture book", "to read", "A「読みますか。」B「はい。」", "よ", "A: Will you read it? / B: Yes."])
    }

    /// Tout dans une seule rangée, catégorie sous le numéro, et du chinois au lieu du vietnamien.
    func testOneRowPerWord() {
        let entries = read("<table><tr><td>1<br>動</td><td>洗う<br>あら<br>to wash<br>洗</td><td>皿を洗います。<br>さら あら<br>I wash the dishes.<br>我洗盘子。</td></tr></table>")
        XCTAssertEqual([entries[0].kind, entries[0].word, entries[0].furigana, entries[0].meaning], ["動", "洗う", "あら", "to wash"])
        XCTAssertEqual(entries[0].translation, "I wash the dishes.")
        XCTAssertEqual(read("<table><tr><td>1</td><td>れんしゅうくする〉</td><td>れんしゅうします。</td></tr></table>")[0].word, "れんしゅう〈する〉")
        XCTAssertEqual(read("<table><tr><td>1</td><td>よくする</td><td>よくします。</td></tr></table>")[0].word, "よくする")
    }

    /// Un mot nom et adjectif, un mot sur deux lignes, et la marque de l'emploi après chaque phrase.
    func testTwoKindsAndTwoLines() {
        let entries = read("<table><tr><td>1</td><td>静か〈な〉<br>しず</td><td>静かが好きだ。(名)<br>しず す<br>静かな町だ。（ナ形）<br>しず ま2ち</td></tr><tr><td>名<br>大形</td><td>quiet</td><td>I like quiet.</td></tr>"
            + "<tr><td>2</td><td>(水が<br>みず<br>こぼれる</td><td>水がこぼれた。</td></tr><tr><td>動</td><td>to spill</td><td>The water spilled.</td></tr>"
            + "<tr><td>3</td><td>これから<br>でかけます</td><td>これから でかけます。</td></tr><tr><td></td><td>I am going out</td><td>I am going out now.</td></tr></table>")
        XCTAssertEqual(entries.map(\.word), ["静か〈な〉", "(水が こぼれる", "これから でかけます"])
        XCTAssertEqual(entries.map(\.meaning), ["quiet", "to spill", "I am going out"])
        XCTAssertEqual(entries[0].ja, "静かが好きだ。静かな町だ。")
        XCTAssertEqual(entries[1].furigana, "みず")
        let other = read("<table><tr><td>1</td><td>(会社)<br>かいしゃ</td><td>「はい」と、うなずいた。</td></tr><tr><td>名</td><td>company</td><td>He nodded yes.</td></tr></table>")
        XCTAssertEqual([other[0].word, other[0].furigana], ["(会社)", "かいしゃ"])
        let split = read("<table><tr><td>1</td><td>(会社)<br>かい<br>しゃ</td><td>会社です。</td></tr><tr><td>名</td><td>company</td><td>A company.</td></tr></table>")
        XCTAssertEqual(split[0].word, "(会社)")
        XCTAssertEqual(VocabularyPages.sentence(["「はい」と、うなずいた"]).ja, "「はい」と、うなずいた")
        XCTAssertEqual(VocabularyPages.sentence(["「はい」とうなずいた"]).ja, "「はい」とうなずいた")
    }

    /// « 9 » lu pour 3, puis un numéro répété : chacun reprend sa place, sans décaler la suite.
    func testNumbersFollowEachOther() {
        let rows = zip([1, 2, 9, 4, 4, 5], ["ア", "イ", "ウ", "エ", "オ", "カ"]).map { "<tr><td>\($0)</td><td>\($1)ん</td><td>\($1)んです。</td></tr>" }.joined()
        XCTAssertEqual(read("<table>\(rows)</table>").map { "\($0.number)/\($0.rank)" }, ["1/0", "2/0", "3/0", "4/0", "4/1000", "5/0"].sorted { _, _ in false })
    }

    /// Page illustrée : chaque phrase va au mot qu'elle contient ; deux phrases ne se collent jamais.
    func testLoosePageKeepsSentencesApart() {
        let entries = read(["1", "ネコ", "2", "イヌ", "ネコがいる。", "イヌがいる。", "トリがいる。"].joined(separator: "\n\n"))
        XCTAssertEqual(entries.map { "\($0.word) \($0.ja)" }, ["ネコ ネコがいる。", "イヌ イヌがいる。"])
    }

    func testEnglishOnly() {
        XCTAssertEqual(VocabularyPages.english(["to praise khen, khen ngợi"]), "to praise")
        XCTAssertEqual(VocabularyPages.english(["It is loud. Bên ngoài ồn ào."]), "It is loud.")
        XCTAssertEqual(VocabularyPages.english(["tiếng ồn", "吵闹"]), "")
        XCTAssertEqual(VocabularyPages.english(["popularđược thích"]), "popular")
        XCTAssertEqual(VocabularyPages.english(["I may go so far."]), "I may go so far.")
        // Sous iOS 16, `components(separatedBy:)` rend des textes d'Objective-C, rangés en UTF-16 : une position prise dans un autre
        // texte y tombe après la fin, et l'app s'arrêtait à chaque ouverture (1.9.0 (147), 29/12/2026).
        let bridged = Array("……………khấ".utf16)
        XCTAssertEqual(VocabularyPages.ungluedWord(NSString(characters: bridged, length: bridged.count) as String), "…………… khấ")
    }

    /// Le livre n'imprime que la lecture des kanjis : la ligne entière se refait, et une lecture absente se voit.
    func testReadingIsRebuilt() {
        func token(_ surface: String, _ start: Int, _ reading: String) -> MeCab.Token {
            MeCab.Token(surface: surface, range: NSRange(location: start, length: surface.utf16.count), reading: reading, lemma: surface, pos: ["名詞"])
        }
        let text = "JRの単語を読む", tokens = [token("JR", 0, "じぇいあーる"), token("単語", 3, "たんご"), token("読む", 6, "よむ")]
        let all = PrintedReading.build(text, furigana: "たんこ よ", tokens: tokens)
        XCTAssertEqual(all?.reading, "JRのたんごをよむ")
        XCTAssertEqual(all?.missing, [3..<5], "un ゛ perdu : proposé par l'analyseur, confirmé par rien")
        XCTAssertEqual(PrintedReading.build(text, furigana: "たんご よ", tokens: tokens)?.missing, [])
        // さんかい chez l'analyseur, さんがい dans le livre : le livre l'emporte.
        XCTAssertEqual(PrintedReading.build("三階", furigana: "さんがい", tokens: [token("三階", 0, "さんかい")])?.reading, "さんがい")
        XCTAssertEqual(PrintedReading.build("学校", furigana: "がつこう", tokens: [token("学校", 0, "がっこう")]).map { [$0.reading, "\($0.missing.count)"] }, ["がっこう", "0"])
        XCTAssertEqual(PrintedReading.build(text, furigana: "たんご", tokens: tokens)?.missing, [6..<7])
        XCTAssertNil(PrintedReading.build(text, furigana: "たんご", tokens: []))
        XCTAssertEqual(PrintedReading.unglued("単語たんこ", { _ in [token("単語", 0, "たんご")] }).word, "単語")
        // 生 se lit aussi « い » : le « い » de 生きがい n'est pas une lecture collée.
        XCTAssertEqual(PrintedReading.unglued("生きがい", { $0 == "生きがい" ? [token("生きがい", 0, "いきがい")] : [token("生", 0, "い"), token("きが", 1, "きが")] }).word, "生きがい")
        XCTAssertEqual(PrintedReading.unglued("前もってまえ", { $0 == "前もって" ? [token("前もって", 0, "まえもって")] : [token("前", 0, "まえ"), token("もっ", 1, "もっ"), token("てまえ", 3, "てまえ")] }).word, "前もって")
        XCTAssertEqual(PrintedReading.unglued("昼間ひるま", { $0 == "昼間" ? [token("昼間", 0, "ひるま")] : [token("昼間", 0, "ひるま"), token("ひるま", 2, "ひるま")] }).word, "昼間")
        XCTAssertEqual(["$V_{1}$ては", "$$[A] + て$$", "de $20k à $15k", "$$"].map(LessonPages.plain), ["V1ては", "[A] + て", "de $20k à $15k", "$$"])
        XCTAssertEqual(StudyEntry.base("[お]見合い〈する〉"), "見合い")
        // « 純粋な » se range à 純粋 ; « みんな » ne perd rien.
        var draft = VocabularyPages.Draft(number: 1, page: 0, section: 0)
        (draft.word, draft.reading, draft.meaning) = ("純粋な", "じゅんすいな", "pur")
        let na = MeCab.Token(surface: "な", range: NSRange(location: 2, length: 1), reading: "な", lemma: "だ", pos: ["助動詞"])
        let pure = StudyEntry(draft, lesson: "l") { $0.hasSuffix("な") ? [token("純粋", 0, "じゅんすい"), na] : [token("純粋", 0, "じゅんすい")] }
        XCTAssertEqual([pure.word, pure.base, pure.reading], ["純粋な", "純粋", "じゅんすい"])
        (draft.word, draft.reading) = ("みんな", "みんな")
        XCTAssertEqual(StudyEntry(draft, lesson: "l") { _ in [token("みんな", 0, "みんな")] }.base, "みんな")
        XCTAssertEqual(StudyEntry.base("～さん"), "さん")
        XCTAssertEqual(StudyEntry.base("はっきり〔と〕〈する〉"), "はっきり")
    }

    /// Une phrase gardée pour l'examen part du tableau sans emporter les autres rangées.
    func testHidesOnlyItsRow() throws {
        var book = StudyBook(id: "m", title: "", level: "N5", layout: VocabularyPages.name, version: 1, hasWords: false, pages: [:], lessons: [], sentences: [])
        book.sentences = [StudySentence(id: "mot#1", lesson: "a", page: 0, ja: "皿を洗います。", reading: "", translation: "I wash the dishes.", state: .sure)]
        var choices = StudyChoices()
        choices.reserved = ["mot#1"]
        let page = "<table><tr><td>1</td><td>洗う</td><td>皿を洗います。\\nさら あら</td></tr><tr><td>2</td><td>本だな</td><td>本だなは白いです。</td></tr></table>"
        let shown = ReservedText(book, choices).hiding(in: page, page: 0)
        XCTAssertFalse(shown.contains("皿"))
        XCTAssertTrue(shown.contains("本だなは白いです。"))
        book.sentences = [StudySentence(id: "mot#1", lesson: "a", page: 0, ja: "行く。", reading: "", translation: "", state: .sure)]
        XCTAssertEqual(ReservedText(book, choices).hiding(in: "行く。\n来る。", page: 0), "来る。", "très courte, mais entière")
        book.sentences[0].page = -2
        XCTAssertEqual(ReservedText(book, choices).hiding(in: "行く。\n来る。", page: 7), "来る。", "page retirée puis remise : cachée où qu'elle soit")
        book.sentences = [StudySentence(id: "mot#1", lesson: "a", page: 0, ja: "皿を洗います。", reading: "", translation: "I wash the dishes.", state: .sure)]
        // Une fois ses mots reconnus, une page n'est plus que ses mots et ses phrases.
        var draft = VocabularyPages.Draft(number: 1, page: 0, section: 0)
        draft.word = "洗う"
        book.entries = [StudyEntry(draft, lesson: "a", nil)]
        XCTAssertEqual(ReservedText(book, StudyChoices()).hiding(in: page, page: 0), "洗う\n皿を洗います。\n")
        XCTAssertEqual(ReservedText(book, choices).hiding(in: page, page: 0), "洗う\n")
        // La même phrase sous un autre numéro ne la trahit pas.
        draft.number = 2
        book.entries.append(StudyEntry(draft, lesson: "a", nil))
        book.sentences.append(StudySentence(id: "mot#2", lesson: "a", page: 0, ja: "皿を洗います。", reading: "", translation: "", state: .sure))
        XCTAssertEqual(ReservedText(book, choices).hiding(in: page, page: 0), "洗う\n洗う\n")
    }

    /// Le français d'un manuel survit à une relecture, voyage avec la base, et s'ajoute à un livre déjà là.
    func testFrenchTravels() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = StudyFolder(root.appendingPathComponent("mac")), pad = StudyFolder(root.appendingPathComponent("pad"))
        let book = StudyBook(id: "m", title: "Mots", level: "N5", layout: VocabularyPages.name, version: 1, hasWords: false, pages: [0: "a"], lessons: [], sentences: [])
        for folder in [mac, pad] { try folder.save(book) }
        try mac.save(french: ["bookshelf": "étagère"], for: "m")
        try pad.save(french: ["to read": "lire", "bookshelf": "tablette"], for: "m")
        try mac.save(book)
        XCTAssertEqual(try mac.book("m").inFrench("bookshelf"), "étagère")
        let zip = root.appendingPathComponent("base.zip"), work = root.appendingPathComponent("work")
        try mac.export(to: zip)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        XCTAssertEqual(try pad.add(contentsOf: zip, work: work).merged, 1)
        XCTAssertEqual(try pad.french("m"), ["to read": "lire", "bookshelf": "étagère"])
    }
}

final class StudyIndexEntriesTests: XCTestCase {
    /// Le livre de mots et les phrases d'un manuel de grammaire du même niveau font une seule liste, sans doublon.
    func testWordListAndLessonsMakeOneList() {
        func book(_ id: String, _ layout: String, _ sentences: [StudySentence]) -> StudyBook {
            StudyBook(id: id, title: id, level: "N4", layout: layout, version: 1, hasWords: true, pages: [:], lessons: [StudyLesson(id: "a", number: 1, title: "a", reading: "", page: 0, meaning: "", forms: [], notes: [])], sentences: sentences)
        }
        func draft(_ number: Int, _ word: String, _ meaning: String) -> VocabularyPages.Draft {
            var draft = VocabularyPages.Draft(number: number, page: 0, section: 0)
            (draft.word, draft.meaning) = (word, meaning)
            return draft
        }
        var sentence = StudySentence(id: "a#1", lesson: "a", page: 0, ja: "窓と机", reading: "まどとつくえ", translation: "", state: .sure)
        sentence.words = [StudyWord(start: 0, end: 1, tail: 1, base: "窓", reading: "まど", isSure: true, kind: "名詞", form: ""), StudyWord(start: 2, end: 3, tail: 3, base: "机", reading: "つくえ", isSure: true, kind: "名詞", form: "")]
        var words = book("mots", VocabularyPages.name, [])
        words.entries = [StudyEntry(draft(1, "窓", "window"), lesson: "a", nil), StudyEntry(draft(2, "いす", "chair"), lesson: "a", nil)]
        words.french = ["window": "fenêtre"]
        let index = StudyIndex([(book("cours", LessonPages.name, [sentence]), StudyChoices()), (words, StudyChoices())])
        XCTAssertEqual(index.words.map(\.base), ["窓", "机", "いす"])
        XCTAssertEqual(index.word("窓").map { [$0.reading, $0.meaning, "\($0.isFrench)", "\($0.lessons.count)"] }, ["まど", "fenêtre", "true", "2"])
        XCTAssertEqual(index.word("いす").map { [$0.reading, $0.meaning, "\($0.isFrench)"] }, ["いす", "chair", "false"])
        // Un mot en hiragana compte s'il est dans un livre de mots : « いす », pas « もの » ni le « いる » de 食べている.
        sentence.ja = "いすともの"
        sentence.words = [StudyWord(start: 0, end: 2, tail: 2, base: "いす", reading: "いす", isSure: true, kind: "名詞", form: ""), StudyWord(start: 3, end: 5, tail: 5, base: "もの", reading: "もの", isSure: true, kind: "名詞", form: "")]
        let kana = StudyIndex([(book("cours", LessonPages.name, [sentence]), StudyChoices()), (words, StudyChoices())])
        XCTAssertEqual(kana.word("いす")?.lessons.count, 2)
        XCTAssertNil(kana.word("もの"))

        // « ため » (même âge) : « 雨のため » ne l'illustre pas.
        words.entries = [StudyEntry(draft(3, "ため", "same age"), lesson: "a", nil)]
        sentence.ja = "雨のため"
        sentence.words = [StudyWord(start: 2, end: 4, tail: 4, base: "ため", reading: "ため", isSure: true, kind: "名詞-普通名詞-副詞可能", form: "")]
        XCTAssertEqual(StudyIndex([(book("cours", LessonPages.name, [sentence]), StudyChoices()), (words, StudyChoices())]).word("ため")?.lessons.count, 1)
    }

    /// Les phrases d'un mot : le niveau facile d'abord, le livre de mots avant le cours, et la phrase tout en kana de sa ligne.
    func testExamplesOfAWord() throws {
        func book(_ id: String, _ level: String, _ layout: String, _ sentences: [StudySentence]) -> StudyBook {
            StudyBook(id: id, title: id, level: level, layout: layout, version: 1, hasWords: true, pages: [:], lessons: [], sentences: sentences)
        }
        func sentence(_ id: String, _ ja: String, _ base: String? = nil) -> StudySentence {
            let words = base.map { [StudyWord(start: 0, end: 1, tail: 2, base: $0, reading: "", isSure: true, kind: "名詞", form: "")] } ?? []
            return StudySentence(id: id, lesson: "a", page: 0, ja: ja, reading: "", translation: "", state: .sure, words: words)
        }
        func entry(_ number: Int, _ word: String, _ reading: String) -> StudyEntry {
            var draft = VocabularyPages.Draft(number: number, page: 0, section: 0)
            (draft.word, draft.reading) = (word, reading)
            return StudyEntry(draft, lesson: "a", nil)
        }
        var list = book("mots", "N4", VocabularyPages.name, [sentence("mot#1", "まどをあける"), sentence("mot#2", "ためになる", "ため")])
        list.entries = [entry(1, "窓", "まど"), entry(2, "ため", "ため")]
        let examples = StudyExamples([book("dur", "N1", "x", [sentence("a#1", "窓辺", "窓")]), book("cours", "N4", "x", [sentence("a#1", "窓だ", "窓"), sentence("a#2", "窓よ", "窓"), sentence("a#3", "ため息", "ため")]), list])
        func found(_ base: String, _ limit: Int = 9, _ isWanted: (StudyBook, StudySentence) -> Bool = { _, _ in true }) -> [String] {
            examples.sentences(with: base, limit: limit, where: isWanted).map { "\($0.sentence.ja) \($0.mark.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "")" }
        }
        XCTAssertEqual(found("窓"), ["まどをあける 0-2", "窓だ 0-2", "窓よ 0-2", "窓辺 0-2"])
        XCTAssertEqual(found("窓", 2), ["まどをあける 0-2", "窓だ 0-2"])
        XCTAssertEqual(found("窓", 1) { book, sentence in book.id == "cours" && sentence.id != "a#1" }, ["窓よ 0-2"])
        XCTAssertEqual(found("ため"), ["ためになる 0-2"], "« ため息 » n'illustre pas « ため »")
        XCTAssertEqual(found("absent"), [])
    }

    /// « 青い » : bleu au N5, immature au N1. Les deux se lisent, le plus facile d'abord ; un sens déjà dit ne se répète pas, une autre lecture se montre.
    func testEverySenseOfAWord() throws {
        func index(_ level: String, _ meanings: [String], _ french: [String: String]) -> StudyIndex {
            var book = StudyBook(id: level, title: level, level: level, layout: VocabularyPages.name, version: 1, hasWords: false, pages: [:], lessons: [], sentences: [])
            book.entries = meanings.enumerated().map { number, meaning in
                var draft = VocabularyPages.Draft(number: number, page: 0, section: 0)
                (draft.word, draft.reading, draft.meaning) = ("青い", "あおい", meaning)
                return StudyEntry(draft, lesson: "\(number)", nil)
            }
            book.french = french
            return StudyIndex([(book, StudyChoices())])
        }
        let french = ["blue": "bleu, azur (ciel)", "azure": "azur", "green": "① immature ② vert", "raw": "vert"]
        let words = try [index("N5", ["azure", "blue", "untranslated"], french), index("N3", ["pale"], [:]), index("N1", ["green", "blue", "raw"], french)].map { try XCTUnwrap($0.word("青い")) }
        XCTAssertEqual(words.map { $0.senses.map(\.text) }, [["bleu, azur (ciel)"], ["pale"], ["① immature ② vert", "bleu, azur (ciel)"]])
        let merged = try XCTUnwrap(StudyIndex.Word.merged(words))
        XCTAssertEqual(merged.meaning, "bleu, azur (ciel) ; ① immature ② vert")
        XCTAssertEqual(merged.lessons, ["N5/0", "N5/1", "N5/2", "N3/0", "N1/0", "N1/1", "N1/2"])
        XCTAssertEqual(StudyIndex.Word.merged([words[1], words[0]])?.meaning, "bleu, azur (ciel)")
        let guide = try [index("N5", ["tour"], ["tour": "visite, guider"]), index("N4", ["guide"], ["guide": "guider, renseigner"])].map { try XCTUnwrap($0.word("青い")) }
        XCTAssertEqual(StudyIndex.Word.merged(guide)?.meaning, "visite, guider ; renseigner", "« guider » n'est pas dit deux fois")
        let back = try [index("N5", ["back"], ["back": "derrière"]), index("N3", ["rear"], ["rear": "fond, arrière, derrière"])].map { try XCTUnwrap($0.word("青い")) }
        XCTAssertEqual(StudyIndex.Word.merged(back)?.meaning, "derrière, fond, arrière", "le mot du livre facile reste devant")
        let twice = try [index("N5", ["back"], ["back": "derrière"]), index("N4", ["rear"], ["rear": "arrière"]), index("N3", ["all"], ["all": "fond, arrière, derrière"])].map { try XCTUnwrap($0.word("青い")) }
        XCTAssertEqual(StudyIndex.Word.merged(twice)?.meaning, "derrière, fond ; arrière", "« arrière » n'est pas dit deux fois")
        let wear = try [index("N5", ["wear"], ["wear": "mettre (des lunettes)"]), index("N4", ["spend"], ["spend": "mettre (du temps, de l'argent)"]), index("N3", ["put"], ["put": "mettre"])]
            .map { try XCTUnwrap($0.word("青い")) }
        XCTAssertEqual(StudyIndex.Word.merged(wear)?.meaning, "mettre (des lunettes) ; mettre (du temps, de l'argent)", "deux précisions, deux sens")

        var book = StudyBook(id: "m", title: "m", level: "N3", layout: VocabularyPages.name, version: 1, hasWords: false, pages: [:], lessons: [], sentences: [])
        book.entries = [("にんき", "popularité"), ("ひとけ", "présence humaine"), ("にんき", "popularité")].enumerated().map { number, word in
            var draft = VocabularyPages.Draft(number: number, page: 0, section: 0)
            (draft.word, draft.reading, draft.meaning) = ("人気", word.0, word.1)
            return StudyEntry(draft, lesson: "a", nil)
        }
        XCTAssertEqual(StudyIndex([(book, StudyChoices())]).word("人気").map { [$0.reading, $0.meaning] }, ["にんき", "popularité ; ひとけ : présence humaine"])
    }

    /// Deux mots partagent le même sens anglais : chacun garde son français.
    func testEachWordKeepsItsOwnFrench() {
        var book = StudyBook(id: "mots", title: "mots", level: "N5", layout: VocabularyPages.name, version: 1, hasWords: false, pages: [:], lessons: [], sentences: [])
        book.entries = [("こうえん", "park"), ("とめる", "park"), ("ほん", "book")].enumerated().map { number, word in
            var draft = VocabularyPages.Draft(number: number, page: 0, section: 0)
            (draft.word, draft.reading, draft.meaning) = (word.0, word.0, word.1)
            return StudyEntry(draft, lesson: "a", nil)
        }
        book.french = ["park": "parc", "とめる\tpark": "garer"]
        XCTAssertEqual(book.entries.map(book.french), ["parc", "garer", nil])
        let index = StudyIndex([(book, StudyChoices())])
        XCTAssertEqual(["こうえん", "とめる", "ほん"].map { index.word($0)?.meaning }, ["parc", "garer", "book"])
    }

    /// « わからない » et « 分からない » : une fiche, une carte. « こと » reste en kana, « よる » aussi (夜 ou 寄る), et « つく » n'est pas 吐く, lu はく.
    func testKanaAndKanjiMakeOneWord() {
        func book(_ id: String, _ words: [(String, String?, String)]) -> StudyBook {
            var sentence = StudySentence(id: "mot#1", lesson: "a", page: 0, ja: words.map(\.2).joined(), reading: "", translation: "", state: .sure), start = 0
            sentence.words = words.map { base, lemma, text in
                defer { start += text.count }
                return StudyWord(start: start, end: start + text.count, tail: start + text.count, base: base, lemma: lemma, reading: ["分から": "わから", "事": "こと", "夜": "よる", "寄る": "よる", "吐く": "はく"][text] ?? text, isSure: true, kind: "動詞", form: "")
            }
            return StudyBook(id: id, title: id, level: "N4", layout: LessonPages.name, version: 1, hasWords: true, pages: [:], lessons: [], sentences: [sentence])
        }
        let kana = book("facile", [("わかる", "分かる", "わから"), ("こと", "事", "こと"), ("こと", "事", "こと"), ("こと", "事", "こと"), ("こと", "事", "こと"), ("よる", "夜", "よる"), ("よる", "寄る", "よる"), ("つく", "吐く", "つく")])
        var books = [kana, book("suite", [("分かる", nil, "分から"), ("事", nil, "事"), ("夜", nil, "夜"), ("寄る", nil, "寄る"), ("吐く", nil, "吐く")])]
        var draft = VocabularyPages.Draft(number: 1, page: 0, section: 0)
        (draft.word, draft.reading, draft.meaning) = ("わかる", "わかる", "comprendre")
        books[0].entries = [StudyEntry(draft, lesson: "a", nil)]
        let unified = StudySpelling.unified(books)
        XCTAssertEqual(unified[0].sentences[0].words.map(\.base), ["分かる", "こと", "こと", "こと", "こと", "よる", "よる", "つく"])
        XCTAssertEqual(unified[0].entries.map { [$0.word, $0.base] }, [["わかる", "分かる"]])
        XCTAssertEqual(StudyIndex(unified.map { ($0, StudyChoices()) }).word("分かる")?.kana, ["わかる"], "une carte déjà faite pour « わかる » se retrouve")
        // Une carte « かみ » ne dit pas si c'est 紙 ou 髪 ; « わかる » n'est que 分かる, même dans deux livres.
        var paper = unified[0]
        paper.entries = [("かみ", "紙"), ("かみ", "髪"), ("わかる", "分かる")].map { word, base in
            (draft.word, draft.reading) = (word, word)
            var entry = StudyEntry(draft, lesson: "a", nil)
            entry.base = base
            return entry
        }
        paper.sentences = []
        let listed = [StudyIndex([(paper, StudyChoices())]), StudyIndex(unified.map { ($0, StudyChoices()) })].flatMap(\.words)
        XCTAssertEqual(StudyIndex.kanaSpellings(listed), ["分かる": ["わかる"]])
        XCTAssertEqual(StudySpelling.unified(unified).flatMap(\.sentences), unified.flatMap(\.sentences))
        // Un livre de mots apprend « よる » sans phrase : 夜 ou 寄る, il reste en kana. Une phrase qui dit autre chose garde aussi le kana.
        (draft.word, draft.reading, draft.meaning) = ("よる", "よる", "nuit")
        var list = book("mots", [])
        list.entries = [StudyEntry(draft, lesson: "a", nil)]
        XCTAssertEqual(StudySpelling.unified(books + [list])[2].entries.map(\.base), ["よる"])
        (draft.word, draft.reading) = ("わかる", "わかる")
        list.sentences[0] = StudySentence(id: "mot#1", lesson: "a", page: 0, ja: "わかる", reading: "わかる", translation: "", state: .sure)
        list.sentences[0].words = [StudyWord(start: 0, end: 3, tail: 3, base: "わかる", lemma: "別る", reading: "わかる", isSure: true, kind: "動詞", form: "")]
        list.entries = [StudyEntry(draft, lesson: "a", nil)]
        XCTAssertEqual(StudySpelling.unified(books + [list])[2].entries.map(\.base), ["わかる"])
        let word = StudyIndex(unified.map { ($0, StudyChoices()) }).word("分かる")
        XCTAssertEqual(word.map { [$0.reading, $0.meaning, "\($0.lessons.count)"] }, ["わかる", "comprendre", "2"])
    }

    func testSearchFindsWordsNotPiecesOfWords() {
        XCTAssertEqual(StudySearch.rank("pendant", in: ["cependant ; mais", "pendant que ; entre"]), 0)
        XCTAssertNil(StudySearch.rank("pendant", in: ["cependant", "soins aux personnes dépendantes", "indépendant"]))
        XCTAssertEqual(StudySearch.rank("etud", in: ["l'étude"]), 1, "sans accent, après une apostrophe, début du mot")
        XCTAssertEqual(StudySearch.rank("青", in: ["真っ青な"]), 1)
        XCTAssertEqual(StudySearch.rank("あおい", in: ["青い", "あおい"]), 0)
        XCTAssertNil(StudySearch.rank("", in: ["青い"]))
        let easy = [(name: "家庭", fields: ["maison ; foyer"]), (name: "毎日", fields: ["maisonnée"])], hard = [(name: "家", fields: ["maison"]), (name: "毎日", fields: ["maison"]), (name: "山", fields: ["montagne"])]
        XCTAssertEqual(StudySearch.best("maison", [easy, hard]), ["家庭", "家", "毎日"], "le plus facile, puis le plus court")
        XCTAssertEqual(StudySearch.best("maiso", [easy, hard]), ["家庭", "毎日", "家"])
    }

    /// La lettre suivante abandonne la recherche en cours : elle s'arrête au lieu de finir pour rien.
    func testAbandonedSearchStops() async {
        let search = Task { () -> [String] in
            while !Task.isCancelled { await Task.yield() }
            return StudySearch.best("maison", [[(name: "家", fields: ["maison"])]])
        }
        search.cancel()
        let found = await search.value
        XCTAssertEqual(found, [])
    }
}

private extension StudyBook {
    /// La relecture d'un document de `count` pages.
    func renewed(by reading: StudyBook, count: Int) -> StudyBook {
        var reading = reading
        reading.count = count
        return renewed(by: reading)
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import MorphologyKit
import ReaderCore
import XCTest
@testable import ReviewKit

/// L'étape « lire » : la phrase ne sert que si le mot s'y lit comme sur la carte, et si rien n'y donne la réponse. Au doute, le mot seul.
/// Avec l'analyseur du système ; avec UniDic aussi : `KYOKASHO_UNIDIC=<dossier dicdir> swift test --filter CardReadingTests`.
final class CardReadingTests: XCTestCase {
    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["KYOKASHO_UNIDIC"] else { return }
        let mecab = try MeCab(dictionary: URL(fileURLWithPath: path))
        ReaderCore.Furigana.analyzer = { mecab.tokens($0).map { ($0.range, $0.reading) } }
    }

    override func tearDown() { ReaderCore.Furigana.analyzer = nil }

    /// Comme `CardFace`.
    private func asks(_ html: String, _ word: String = "約束", _ reading: String = "やくそく") -> Bool {
        let sentence = CardSentence(html) { WordExamples.place(of: word, in: $0) }
        return sentence.asksReading(of: word, reading, rubies: ReaderCore.Furigana.rubies(for: sentence.text).map { .init(range: $0.range, reading: $0.reading) })
    }

    func testAnOrdinarySentenceIsAsked() {
        for (html, word, reading) in [("友だちとの<b>約束</b>を忘れた。", "約束", "やくそく"), ("父は「<b>約束</b>だ」と言った。", "約束", "やくそく"), ("<b>約束</b>（大事）した。", "約束", "やくそく"),
                                      ("<b><ruby>約束<rp>(</rp><rt>やくそく</rt><rp>)</rp></ruby></b>した。", "約束", "やくそく"),
                                      ("パンを<b>食べた</b>。", "食べる", "たべる"), ("食堂で食べた。", "食べる", "たべる"), ("やっと書き上げた。", "書き上げる", "かきあげる"),
                                      ("毎朝お茶を飲む。", "お茶", "おちゃ"), ("この山は高くて大変だ。", "高い", "たかい"), ("あの人だけが笑った。", "人", "ひと"),
                                      ("<b>木</b>を切るときは、危ない。", "木", "き"), ("母は元気です。", "母", "はは"), ("図書館で本を読みます。", "図書館", "としょかん"), ("お母さんは元気ですか。", "お母さん", "おかあさん")] {
            XCTAssertTrue(asks(html, word, reading), html)
        }
    }

    func testAnotherReadingIsNeverAsked() {
        for (html, word, reading) in [("お母さん、母は英語で何と言いますか。", "母", "はは"), ("お母さんは元気ですか。", "母", "はは"), ("3人の中で、あの人だけが笑った。", "人", "ひと"),
                                      ("３人で行く。", "人", "ひと"), ("三人で行く。", "人", "ひと"), ("<b>人</b>々が集まる。", "人", "ひと"),
                                      ("準備が<b>出来る</b>まで待ってください。", "来る", "くる"), ("準備が出<b>来る</b>まで待つ。", "来る", "くる"), ("準備が出来るまで、ここに来てください。", "来る", "くる"),
                                      ("この店は<b>大人気</b>です。", "大人", "おとな"), ("この店は<b>大人</b>気です。", "大人", "おとな"), ("目<b>立つ</b>色だ。", "立つ", "たつ"),
                                      ("<b>猫</b>と犬がいる。", "犬", "いぬ"), ("<b>食堂</b>の食事。", "食事", "しょくじ"), ("部屋に<b>入る</b>前に、かばんをロッカーに入れる。", "入れる", "いれる"),
                                      ("駅に着いた。", "着る", "きる"),
                                      ("今日は四月の<b><ruby>一日<rt>ついたち</rt></ruby></b>です。", "一日", "いちにち"), ("<ruby>一日<rt>ついたち</rt></ruby>中寝ていた。", "一日", "いちにち")] {
            XCTAssertFalse(asks(html, word, reading), html)
        }
    }

    /// Aussi pour les furigana des pages : les deux analyseurs lisent はは dans お母さん.
    func testFamilyNamesBeforeSan() {
        func readings(_ text: String) -> [String] { ReaderCore.Furigana.rubies(for: text).map(\.reading) }
        XCTAssertEqual(readings("お母さんと母"), ["かあ", "はは"])
        XCTAssertEqual(readings("お父さん、お兄さん、お姉ちゃん"), ["とう", "にい", "ねえ"])
        XCTAssertEqual(readings("お祖母さん、お祖父さま"), ["ばあ", "じい"])
        XCTAssertEqual(readings("父と兄は、お客さん"), ["ちち", "あに", "きゃく"])
    }

    /// Recette de la 149 : l'analyseur découpe court (« アメリカ | 人 », « 一 | 杯 ») et donne la lecture du morceau seul. Les voisins la corrigent.
    /// Texte d'un PDF sur iPad : mêmes lectures, à leur place dans le texte donné.
    func testSplitKanaReadTheSame() throws {
        for text in ["が来れば場所", "いつでも来られる", "ご飯が来ない"] {
            let split = text.decomposedStringWithCanonicalMapping, whole = ReaderCore.Furigana.rubies(for: text), found = ReaderCore.Furigana.rubies(for: split)
            XCTAssertNotEqual(split.utf16.count, text.utf16.count)
            XCTAssertFalse(whole.isEmpty)
            XCTAssertEqual(found.map(\.reading), whole.map(\.reading), text)
            XCTAssertEqual(found.map(\.range), whole.map(\.range), text)
            XCTAssertEqual(found.map { (split as NSString).substring(with: $0.utf16) }, whole.map { (text as NSString).substring(with: $0.utf16) }, text)
        }
    }

    func testReadingsFollowTheirNeighbours() throws {
        try XCTSkipIf(ReaderCore.Furigana.analyzer == nil, "les découpes d'UniDic")
        func readings(_ text: String) -> String { ReaderCore.Furigana.rubies(for: text).map(\.reading).joined(separator: " ") }
        for (text, expected) in [
            ("何を買う？", "なに か"), ("何が好き？", "なに す"), ("何か飲む？", "なに の"), ("何ですか。", "なん"), ("何の本？", "なん ほん"), ("何か月", "なん げつ"),
            ("外で食べた後で帰る。", "そと た あと かえ"), ("その後、帰る。", "ご かえ"), ("明日は雨だ。", "あした あめ"), ("猫は今日庭に来た。", "ねこ きょう にわ き"),
            ("間", "あいだ"), ("while: 間 【あいだ】", "あいだ"), ("寝ない間に", "ね あいだ"), ("バスに間に合う。", "ま あ"), ("妹は絵が上手ではない。", "いもうと え じょうず"),
            ("姉はカナダ人だ。", "あね じん"), ("姉は外国人だ。", "あね がいこく じん"), ("子どもが三人いる。", "こ さん にん"), ("あの人は誰？", "ひと だれ"),
            ("世界中で歌う。", "せかい じゅう うた"), ("授業中に寝る。", "じゅぎょう ちゅう ね"), ("風邪気味だ。", "かぜ ぎみ"), ("気味が悪い。", "きみ わる"),
            ("誕生日", "たんじょう び"), ("晴れた日", "は ひ"), ("年を取る。", "とし と"), ("年に二回", "ねん に かい"), ("米を洗う。", "こめ あら"),
            ("犬が一匹いる。", "いぬ いっ ぴき"), ("一回だけ", "いっ かい"), ("一度だけ", "いち ど"), ("鉛筆を3本買う。", "えんぴつ ぼん か"), ("30分待つ。", "ぷん ま"), ("5分待つ。", "ふん ま"),
            ("富士山", "ふじ さん"),
            ("もう一つ買う。", "ひと か"), ("猫は一晩中寝た。", "ねこ ひと ばん じゅう ね"), ("姉は社会人だ。", "あね しゃかい じん"), ("6月は暑い。", "がつ あつ"), ("月が丸い。", "つき まる"),
            ("5分で着く。", "ふん つ"), ("4分待つ。", "ぷん ま"), ("四分待つ。", "よん ぷん ま"), ("鉛筆を4本買う。", "えんぴつ ほん か"),
            ("三分の一", "さん ぶん いち"), ("六分の一", "ろく ぶん いち"), ("八分の一", "はち ぶん いち"), ("何時まで寝る？", "なん じ ね"), ("何時ごろ寝る？", "なん じ ね"), ("姉は1日に2回来る。", "あね にち かい く"), ("姉は今学校にいる。", "あね いま がっこう"),
            ("7時頃に寝る。", "じ ごろ ね"), ("子どもの頃", "こ ころ"), ("どうぞお入りください。", "はい"), ("友だちを来させる。", "とも こ"), ("来させた", "こ"), ("来れば", "く"), ("来ました", "き")
        ] { XCTAssertEqual(readings(text), expected, text) }
        // « 2人 » : la lecture couvre aussi le chiffre.
        XCTAssertEqual(ReaderCore.Furigana.rubies(for: "妹と2人で").map { "\($0.range) \($0.utf16) \($0.reading)" }, ["0..<1 {0, 1} いもうと", "2..<4 {2, 2} ふたり"])
        XCTAssertEqual(readings("12人で"), "にん")
        XCTAssertEqual(readings("4月1日に"), "がつ ついたち")
    }

    /// Certains manuels numériques écrivent 日, 手 ou 長 avec des signes jumeaux, inconnus des analyseurs.
    func testTwinSignsReadLikeTheirKanji() {
        func readings(_ text: String) -> [String] { ReaderCore.Furigana.rubies(for: text).map { "\($0.range) \($0.reading)" } }
        XCTAssertEqual(readings("昨\u{2F47}、\u{2F29}さな\u{2F9E}を\u{2F92}た。"), readings("昨日、小さな車を見た。"))
        XCTAssertEqual(readings("\u{2ED1}い\u{2F42}\u{2F26}"), readings("長い文子"))
        XCTAssertFalse(readings("昨\u{2F47}").isEmpty)
    }

    /// Corriger le mot ou la lecture d'une carte ne refait pas son champ « Furigana » : le dos ne montre pas l'ancienne lecture.
    func testAnOutdatedFuriganaFieldIsIgnored() {
        func own(_ field: String, _ word: String, _ reading: String) -> String? { ReviewKit.Furigana.parse(field, for: word, reading)?.map { "\($0.0):\($0.1)" }.joined(separator: " ") }
        XCTAssertNil(own(CardFields.furigana("市場", "しじょう"), "市場", "いちば"))
        XCTAssertNil(own(CardFields.furigana("着る", "きる"), "切る", "きる"))
        XCTAssertNil(own("約束", "約束", "やくそく"), "lecture ajoutée après coup")
        XCTAssertNil(own("", "約束", "やくそく"))
        XCTAssertEqual(own("市[いち]場[ば]", "市場", "いちば"), "市:いち 場:ば", "un découpage fait à la main reste")
        XCTAssertEqual(own("約束[やくそく]", "約束", ""), "約束:やくそく", "sans lecture, celle du champ")
        for (word, reading) in [("お母さん", "おかあさん"), ("食べ物", "たべもの"), ("書き上げる", "かきあげる"), ("消しゴム", "けしゴム"), ("消しゴム", "けしごむ"), ("人々", "ひとびと")] {
            XCTAssertNotNil(own(CardFields.furigana(word, reading), word, reading), word)
        }
    }

    /// Une phrase écrite à la main de travers s'affiche sans couleur ; elle n'arrête pas l'app.
    func testABrokenSentenceIsHarmless() {
        XCTAssertEqual(CardSentence(" <ruby>[x]<rt>", furigana: true).text, "")
        let merged = CardSentence("\r<b></i>\nか</b>")
        XCTAssertNil(merged.mark)
        XCTAssertEqual(merged.withoutAnswer([]), [])
    }

    /// La lecture imprimée dans la page compte, même quand l'analyseur en donne une autre.
    func testAPrintedReadingIsChecked() {
        let rubies = [CardSentence.Ruby(range: 0..<2, reading: "いちにち")]
        for (html, isAsked) in [("<b><ruby>一日<rt>いちにち</rt></ruby></b>寝た。", true), ("<b><ruby>一日<rt>ついたち</rt></ruby></b>です。", false),
                                ("<b><ruby class=\"a\">一日<rt class=\"yomi\">ついたち</rt></ruby></b>です。", false), ("<b><ruby>一<rt>いち</rt>日<rt>にち</rt></ruby></b>寝た。", true)] {
            let sentence = CardSentence(html) { $0.range(of: "一日") }
            XCTAssertEqual(sentence.asksReading(of: "一日", "いちにち", rubies: rubies), isAsked, html)
        }
    }

    func testTheSentenceNeverGivesTheReadingAway() {
        for given in ["<b>約束[やくそく]</b>した。", "<b>約束</b>（やくそく）した。", "<b>約束</b>&nbsp;（やくそく）した。", "<b>約束</b><br>（ やくそく ）した。", "<b>約束</b>【やくそく】した。",
                      "<b>約束</b>（やくそく、名詞）した。", "<b>約束</b>（名詞、やくそく）した。", "<b>約束</b> やくそく した。", "<b>約束</b>／ヤクソク／した。", "父の<b>やくそく</b>を守る。", "はじめまして。"] {
            XCTAssertFalse(asks(given), given)
        }
        for (html, word, reading) in [("<b>人々</b>　(ひとびと)が集まる。", "人々", "ひとびと"), ("<b>食べた</b>（たべた）。", "食べる", "たべる"), ("<b>食べた</b>はたべたとよみます。", "食べる", "たべる"),
                                      ("<b>木</b>〈き〉を切る。", "木", "き"), ("<b>木</b>、き、を切る。", "木", "き"), ("<b>猫</b>／ネコ／が寝ている。", "猫", "ねこ"), ("<b>猫</b>はネコとも書く。", "猫", "ねこ"),
                                      ("この漢字、<b>猫</b>はネコと読みます。", "猫", "ねこ"), ("ねこを漢字で書くと「<b>猫</b>」です。", "猫", "ねこ"), ("「<b>猫</b>」の読み方はねこです。", "猫", "ねこ"),
                                      ("きを漢字で書くと「<b>木</b>」です。", "木", "き"), ("「<b>木</b>」の読み方はきです。", "木", "き"),
                                      ("「<b>木</b>」の訓読みはきです。", "木", "き"), ("「<b>木</b>」のくんよみはきです。", "木", "き"), ("「<b>木</b>」の読みはきです。", "木", "き")] {
            XCTAssertFalse(asks(html, word, reading), html)
        }
    }
}

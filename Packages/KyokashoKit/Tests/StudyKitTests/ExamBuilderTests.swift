// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import StudyKit

/// Phrases écrites pour ces tests : aucun texte de manuel dans le dépôt.
final class ExamBuilderTests: XCTestCase {
    private static let noun = "名詞-普通名詞-サ変可能"
    /// « <nom>を<verbe>るために<nom>へ行く » : un mot, une tournure, quatre morceaux.
    private static func sentence(_ index: Int, noun: String, reading: String, lesson: String, pattern: String, meaning: String, owner: String = "妹", translation: String = "traduite") -> ExamSentence {
        let ja = "\(owner)の\(noun)を見る\(pattern)町へ行く。"
        let a = noun.count, p = 5 + a, q = p + pattern.count
        return ExamSentence(key: "livre/\(lesson)#\(index)", book: "livre", page: index, lesson: lesson, title: lesson, meaning: meaning, level: "N2", ja: ja, translation: translation,
                            rubies: [.init(start: 2, end: 2 + a, reading: reading)], mark: p..<q,
                            words: [StudyWord(start: 2, end: 2 + a, tail: 2 + a, base: noun, reading: reading, isSure: true, kind: Self.noun, form: ""),
                                    StudyWord(start: 3 + a, end: 5 + a, tail: 5 + a, base: "見る", reading: "みる", isSure: true, kind: "動詞-一般", form: "連体形-一般")],
                            cuts: [0, 2, 3 + a, q, q + 2])
    }
    private static let nouns = [("練習", "れんしゅう"), ("試験", "しけん"), ("旅行", "りょこう"), ("発表", "はっぴょう"), ("運動", "うんどう"), ("工事", "こうじ")]
    private static let patterns = [("つもりで", "intention"), ("ために", "purpose"), ("前に", "before"), ("ところで", "while"), ("おかげで", "thanks to"), ("たびに", "every time")]
    private static let known: [ExamSentence] = patterns.enumerated().flatMap { l, pattern in
        nouns.enumerated().map { n, noun in sentence(n, noun: noun.0, reading: noun.1, lesson: pattern.0, pattern: pattern.0, meaning: pattern.1, owner: "兄") }
    }
    private static let pool: [ExamSentence] = patterns.enumerated().flatMap { l, pattern in
        [sentence(50, noun: "練習", reading: "れんしゅう", lesson: pattern.0, pattern: pattern.0, meaning: pattern.1), sentence(51, noun: "試験", reading: "しけん", lesson: pattern.0, pattern: pattern.0, meaning: pattern.1)]
    }
    private static let sounds: [Character: [String]] = ["練": ["れん"], "習": ["しゅう", "じゅ"], "試": ["し"], "験": ["けん", "げん"]]
    private static let lookups = ExamLookups(readings: { word in
        // 連習 est donné comme une autre façon d'écrire れんしゅう : à ne jamais proposer.
        ["練習": ["れんしゅう"], "連習": ["れんしゅう"], "試験": ["しけん"], "見る": ["みる"]][word] ?? []
    }, sounds: { sounds[$0] ?? [] }, lookalikes: { ["練": ["連", "錬", "棟"], "習": ["翌", "翁"], "試": ["誠", "式"], "験": ["険", "検", "剣"], "見": ["貝", "具", "児"]][$0] ?? [] })

    func testEveryQuestionIsARealSentence() {
        let builder = ExamBuilder(known: Self.known, lookups: Self.lookups)
        for seed in 0..<40 {
            var random = SeededRandom(UInt64(seed))
            let questions = builder.questions([.reading: 2, .writing: 2, .word: 2, .form: 2, .order: 2], from: Self.pool, using: &random)
            XCTAssertEqual(questions.count, 10)
            XCTAssertEqual(Set(questions.map(\.sentence.key)).count, 10, "une phrase sert une fois")
            for question in questions {
                let text = Array(question.sentence.ja)
                XCTAssertTrue(Self.pool.contains { $0.key == question.sentence.key && $0.ja == question.sentence.ja })
                XCTAssertEqual(Set(question.choices).count, 4)
                switch question.part {
                case .reading: XCTAssertTrue(["れんしゅう", "しけん", "みる"].contains(question.choices[question.answer]))
                case .writing:
                    XCTAssertEqual(question.choices[question.answer], String(text[question.zone]))
                    XCTAssertTrue(["れんしゅう", "しけん", "みる"].contains(question.kana), "la question montre le mot en kana, jamais en kanji")
                case .order:
                    XCTAssertEqual(question.order.map { question.choices[$0] }.joined(), String(text[question.zone]), "les morceaux redonnent la phrase")
                    XCTAssertEqual(question.answer, question.order[ExamQuestion.star])
                default: XCTAssertEqual(question.choices[question.answer], String(text[question.zone]))
                }
                XCTAssertFalse(question.choices.contains("連習"), "une autre écriture du même mot serait juste aussi")
            }
        }
    }

    func testKnownReadingIsNeverAWrongAnswer() {
        let twice = ExamLookups(readings: { $0 == "試験" ? ["しけん", "しげん"] : [] }, sounds: Self.lookups.sounds, lookalikes: Self.lookups.lookalikes)
        let builder = ExamBuilder(known: Self.known, lookups: twice)
        for seed in 0..<40 {
            var random = SeededRandom(UInt64(seed))
            for sentence in Self.pool { if let question = builder.question(.reading, sentence, using: &random) { XCTAssertFalse(question.choices.contains("しげん")) } }
        }
    }

    /// Le bon mot se choisit d'après la traduction : sans elle, pas de question.
    func testWordNeedsATranslation() {
        let builder = ExamBuilder(known: Self.known, lookups: nil)
        func asked(_ part: ExamPart, _ translation: String) -> Bool {
            let sentence = Self.sentence(50, noun: "練習", reading: "れんしゅう", lesson: "ために", pattern: "ために", meaning: "purpose", translation: translation)
            return (0..<20).contains { seed in var random = SeededRandom(UInt64(seed)); return builder.question(part, sentence, using: &random) != nil }
        }
        for part in [ExamPart.word, .form] {
            XCTAssertTrue(asked(part, "traduite"))
            XCTAssertFalse(asked(part, ""))
            XCTAssertTrue(ExamQuestion(part: part, sentence: Self.pool[0], zone: 0..<1, choices: [], answer: 0, order: []).isTranslated)
        }
    }

    /// Une tournure que ses phrases placent entre les mêmes lettres passe avant les autres : celles-là se voient sans comprendre la phrase.
    func testWrongFormsFitTheirPlace() {
        func sentence(_ pattern: String, _ ja: String, _ meaning: String) -> ExamSentence {
            let start = ja.range(of: pattern)!, mark = ja.distance(from: ja.startIndex, to: start.lowerBound)..<ja.distance(from: ja.startIndex, to: start.upperBound)
            return ExamSentence(key: "livre/\(pattern)#1", book: "livre", page: 1, lesson: pattern, title: pattern, meaning: meaning, level: "N2", ja: ja, translation: "t", rubies: [], mark: mark, words: [], cuts: [])
        }
        let fit = [sentence("つもりだ", "町へ行くつもりだ。", "intention"), sentence("はずだ", "もう着くはずだ。", "logique"), sentence("そうだ", "雨が降るそうだ。", "rumeur")]
        let unfit = [sentence("ながら", "食べながら話す。", "ensemble"), sentence("によって", "人によって違う。", "selon"), sentence("たまま", "立ったまま寝る。", "inchangé"), sentence("くせに", "子どものくせに強い。", "reproche")]
        let builder = ExamBuilder(known: fit + unfit, lookups: nil), asked = sentence("かもしれない", "来るかもしれない。", "hypothèse")
        for seed in 0..<20 {
            var random = SeededRandom(UInt64(seed))
            XCTAssertEqual(builder.question(.form, asked, using: &random).map { Set($0.choices) }, ["かもしれない", "つもりだ", "はずだ", "そうだ"])
        }
    }

    /// Un sens traduit et l'autre pas : les deux tournures voisines se reconnaissent par le sens du manuel.
    func testMeaningsCompareInTheSameLanguage() {
        func sentence(_ pattern: String, _ meaning: String, _ origin: String?) -> ExamSentence {
            let base = Self.sentence(1, noun: "練習", reading: "れんしゅう", lesson: pattern, pattern: pattern, meaning: meaning)
            return ExamSentence(key: base.key, book: base.book, page: 1, lesson: pattern, title: pattern, meaning: meaning, origin: origin, level: "N2", ja: base.ja, translation: "t",
                                rubies: base.rubies, mark: base.mark, words: base.words, cuts: base.cuts)
        }
        let known = Self.known + [sentence("せいで", "because of", "because of")]
        let builder = ExamBuilder(known: known, lookups: nil)
        func offered(_ origin: String?) -> Bool {
            let asked = sentence("ために", "par la faute de", origin)
            return (0..<40).contains { seed in var random = SeededRandom(UInt64(seed)); return builder.question(.form, asked, using: &random)?.choices.contains("せいで") ?? false }
        }
        XCTAssertFalse(offered("because of"))
        XCTAssertFalse(offered("since"), "« since » et « because » disent la même chose")
        XCTAssertTrue(offered(nil), "sans le sens d'origine, rien ne les rapproche")
    }

    /// Le cours dit aussi « 妹の旅行を… » : 旅行 serait juste à la place de 練習.
    func testWordReadInTheSamePlaceIsNeverAWrongAnswer() {
        let builder = ExamBuilder(known: Self.nouns.enumerated().map { Self.sentence($0, noun: $1.0, reading: $1.1, lesson: "ために", pattern: "ために", meaning: "purpose") }, lookups: nil)
        for seed in 0..<40 {
            var random = SeededRandom(UInt64(seed))
            XCTAssertNil(builder.question(.word, Self.pool[0], using: &random), "tous les noms du cours sont lus à cette place")
        }
    }

    func testCloseMeaningsAreKeptApart() {
        let twin = (0..<6).map { Self.sentence($0, noun: "練習", reading: "れんしゅう", lesson: "べく", pattern: "べく", meaning: "for the purpose of") }
        let builder = ExamBuilder(known: Self.known + twin, lookups: nil)
        let target = Self.pool.first { $0.lesson == "ために" }!
        for seed in 0..<60 {
            var random = SeededRandom(UInt64(seed))
            XCTAssertFalse(builder.question(.form, target, using: &random)!.choices.contains("べく"))
        }
        XCTAssertEqual(ExamBuilder.keywords("because; for the sake of ~"), ["because", "sake"])
    }

    func testAlsoRightIsNeverAskedAgain() {
        let target = Self.pool.first { $0.lesson == "ために" }!
        // « 前には » est la même tournure que « 前に » : l'une jugée juste, l'autre ne revient pas non plus.
        let other = Self.nouns.enumerated().map { Self.sentence(10 + $0, noun: $1.0, reading: $1.1, lesson: "前に", pattern: "前には", meaning: "before") }
        let builder = ExamBuilder(known: Self.known + other, lookups: nil, alsoRight: ["form:\(target.key)": ["前に"], "order:\(target.key)": [""]])
        for seed in 0..<60 {
            var random = SeededRandom(UInt64(seed))
            XCTAssertTrue(builder.question(.form, target, using: &random)!.choices.allSatisfy { !$0.hasPrefix("前に") })
            XCTAssertNil(builder.question(.order, target, using: &random))
        }
    }

    /// « なら | なそうだった » : une tournure qui commence au milieu d'un verbe prend tout le verbe.
    func testOrderNeverCutsAVerb() {
        func whole(_ ja: String, _ mark: Range<Int>, _ word: StudyWord, _ cuts: [Int]) -> String? {
            let sentence = ExamSentence(key: "l/1", book: "l", page: 1, lesson: "l", title: "l", meaning: "", level: "N4", ja: ja, translation: "", rubies: [], mark: mark, words: [word], cuts: cuts)
            return ExamBuilder.whole(sentence).map { String(Array(ja)[$0]) }
        }
        func word(_ start: Int, _ end: Int, _ tail: Int, _ form: String) -> StudyWord { StudyWord(start: start, end: end, tail: tail, base: "x", reading: "x", isSure: true, kind: "動詞", form: form) }
        XCTAssertEqual(whole("暑くならなそうだったから", 4..<10, word(2, 4, 10, "未然形-一般"), [0, 2]), "ならなそうだった")
        XCTAssertEqual(whole("答えづらい質問", 2..<5, word(0, 2, 2, "連用形-一般"), [0, 5]), "答えづらい")
        XCTAssertEqual(whole("壊れてしまえばそれまでだ", 6..<12, word(0, 2, 2, "連用形-一般"), [0]), "壊れてしまえばそれまでだ")
        XCTAssertEqual(whole("走るたびに転ぶ", 2..<5, word(0, 2, 2, "連体形-一般"), [0, 2, 5]), "たびに")
        XCTAssertEqual(whole("見せてあげたかった", 3..<6, word(3, 5, 9, "連用形-一般"), [0]), "見せてあげたかった")
        // Le verbe d'appui n'est pas dans les mots.
        XCTAssertEqual(whole("聞いてみないことには", 4..<10, word(0, 2, 3, "連用形-イ音便"), [0]), "聞いてみないことには")
        XCTAssertEqual(whole("本を見ようによっては", 3..<10, word(0, 1, 1, ""), [0, 2]), "見ようによっては")
        XCTAssertEqual(whole("水も飲めやしない", 4..<8, word(2, 4, 4, "命令形"), [0, 2]), "飲めやしない")
        XCTAssertEqual(whole("知っていながら", 4..<7, word(0, 2, 3, "連用形-促音便"), [0]), "知っていながら")
        XCTAssertEqual(whole("便利なだけに", 3..<6, word(0, 2, 2, ""), [0]), "だけに")
        XCTAssertEqual(whole("ながらく", 0..<4, word(0, 4, 4, ""), [0]), "ながらく")
    }

    func testNeverAskedComesFirst() {
        let builder = ExamBuilder(known: Self.known, lookups: nil), old = Self.pool.dropLast(3).reduce(into: [String: Date]()) { $0[$1.key] = Date() }
        var random = SeededRandom(3)
        let questions = builder.questions([.form: 3], from: Self.pool, asked: old, using: &random)
        XCTAssertEqual(Set(questions.map(\.sentence.key)), Set(Self.pool.suffix(3).map(\.key)))
    }

    func testSmallBaseGivesAShorterExam() {
        var random = SeededRandom(3)
        let builder = ExamBuilder(known: Self.known, lookups: nil)
        let questions = builder.questions([.reading: 5, .word: 5, .form: 5], from: Array(Self.pool.prefix(4)), using: &random)
        XCTAssertEqual(questions.count, 4)
        XCTAssertFalse(questions.contains { $0.part == .reading }, "sans dictionnaire, pas de question de lecture")
        XCTAssertEqual(builder.questions([.reading: 2, .form: 2], from: Self.pool, using: &random).count, 2)
        XCTAssertEqual(builder.questions([.reading: 2, .form: 2], isFilled: true, from: Self.pool, using: &random).map(\.part), [.form, .form, .form, .form], "une partie sans phrase laisse ses questions aux autres")
        XCTAssertEqual(builder.capacity(of: Self.pool)[.reading], 0)
        XCTAssertEqual(builder.capacity(of: Self.pool)[.form], Self.pool.count)
        let silent = Self.sentence(50, noun: "練習", reading: "れんしゅう", lesson: "ために", pattern: "ために", meaning: "purpose", translation: "")
        XCTAssertEqual([ExamPart.word, .form].map { builder.capacity(of: [silent])[$0] }, [0, 0], "sans traduction, pas de question")
        // 572 phrases, mais 16 à remettre dans l'ordre : trois examens, pas cent.
        XCTAssertEqual(ExamBuilder.fresh([.order: 5], capacity: [.order: 16], sentences: 572), 3)
        XCTAssertEqual(ExamBuilder.fresh([.word: 7, .form: 12], capacity: [.word: 500, .form: 500], sentences: 100), 5, "une phrase ne sert qu'une fois")
        XCTAssertEqual(ExamBuilder.fresh([.reading: 5, .writing: 5], capacity: [.reading: 30, .writing: 30], sentences: 80), 3, "les kanjis se lisent et s'écrivent dans les mêmes phrases")
        XCTAssertEqual(ExamBuilder.fresh([.order: 0], capacity: [:], sentences: 9), 0)
    }

    func testScore() {
        var random = SeededRandom(1)
        let questions = ExamBuilder(known: Self.known, lookups: nil).questions([.form: 4], from: Self.pool, using: &random)
        var attempt = ExamAttempt(level: "N2", mode: .exam, limit: nil, questions: questions)
        attempt.answers = [questions[0].answer, (questions[1].answer + 1) % 4, nil, questions[3].answer]
        XCTAssertEqual([attempt.right, attempt.answered], [2, 3])
        attempt.accepted = [1]
        XCTAssertEqual(attempt.right, 3)
        XCTAssertEqual(attempt.byPart.map(\.total), [4])
    }

    /// Le bilan lit la dernière réponse à chaque question : refaite juste, elle n'est plus ratée ; ratée depuis, elle le redevient.
    func testBalance() {
        func question(_ part: ExamPart, _ id: Int, lesson: String = "ために", book: String? = "livre") -> ExamQuestion {
            let sentence = ExamSentence(key: "livre/\(id)", book: book, page: nil, lesson: lesson, title: "〜" + lesson, meaning: "", level: "N2", ja: "あいう", translation: "",
                                        rubies: [], mark: nil, words: [], cuts: [])
            return ExamQuestion(part: part, sentence: sentence, zone: 0..<1, choices: ["a", "b", "c", "d"], answer: 0, order: [])
        }
        func attempt(_ asked: [(ExamQuestion, Int?)], level: String = "N2", mode: ExamAttempt.Mode = .exam) -> ExamAttempt {
            var attempt = ExamAttempt(level: level, mode: mode, limit: nil, questions: asked.map(\.0))
            attempt.answers = asked.map(\.1)
            return attempt
        }
        let forms = (0..<6).map { question(.form, $0, lesson: $0 < 3 ? "ために" : "ばかり") }, kanji = (10..<15).map { question(.reading, $0) }
        // La plus récente d'abord : 0 et 1 refaites juste, 2 ratée à nouveau, 5 laissée blanche.
        let recent = attempt([(forms[0], 0), (forms[1], 0), (forms[2], 3)])
        let old = attempt([(forms[0], 1), (forms[1], 1), (forms[2], 0), (forms[3], 1), (forms[4], 2), (forms[5], nil)] + kanji.map { ($0, 0) } + [(question(.word, 20), 1)])
        let balance = ExamBalance([recent, old, attempt([(question(.order, 30), 1)], level: "N1")], level: "N2") { _ in false }
        XCTAssertEqual(balance.answered, 11)
        XCTAssertEqual(balance.parts.map(\.part), [.form, .reading, .writing, .word, .order], "la plus faible d'abord, puis celles sans assez de réponses")
        XCTAssertEqual(balance.parts.map(\.share), [2.0 / 5, 1, nil, nil, nil], "moins de cinq réponses : pas de pourcentage")
        XCTAssertEqual(balance.missed.map(\.sentence.key), ["livre/2", "livre/3", "livre/4", "livre/5", "livre/20"])
        XCTAssertEqual(balance.lessons.map(\.id), ["ばかり", "ために"], "un mot raté ne dit rien de la tournure de sa phrase")
        XCTAssertEqual(balance.lessons.map(\.missed), [2, 1])
        // Une copie blanche se refait dans « Mes erreurs », mais ne dit rien de lui et ne cache pas ses vraies réponses.
        let blank = ExamBalance([attempt(forms.map { ($0, nil) }), recent, old], level: "N2") { _ in false }
        XCTAssertEqual(blank.answered, 11)
        XCTAssertEqual(blank.parts.first?.share, 2.0 / 5)
        XCTAssertEqual(blank.missed.count, 7)
        // À l'entraînement, une réponse vide est « Je ne sais pas ».
        let unknown = ExamBalance([attempt([(forms[5], nil)], mode: .training), recent, old], level: "N2") { _ in false }
        XCTAssertEqual(unknown.answered, 12)
        XCTAssertEqual(unknown.lessons.map(\.missed), [3, 1])
        // Une phrase écartée depuis était peut-être fausse : elle ne compte ni pour ni contre.
        let cleaned = ExamBalance([recent, old], level: "N2") { $0.key == "livre/3" }
        XCTAssertEqual(cleaned.answered, 10)
        XCTAssertEqual(cleaned.lessons.map(\.missed), [1, 1])
        XCTAssertEqual(ExamBalance([], level: "N2") { _ in false }.answered, 0)
    }
}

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

    func testLatinReadingLine() {
        XCTAssertEqual(ReadingCheck.rubies("私は新車を買った。", reading: "watashi wa shinsha o katta.")?.map(\.reading), ["わたし", "しんしゃ", "か"])
        XCTAssertEqual(ReadingCheck.rubies("大きなケーキと女の人", reading: "ookina keeki to onna no hito")?.map(\.reading), ["おお", "おんな", "ひと"])
        XCTAssertNil(ReadingCheck.rubies("私は車を買った。", reading: "watashi wa kuruma ga katta."))
        XCTAssertTrue(LessonPages.isLatinReading("kare wa mainichi hashitteiru"))
        XCTAssertTrue(LessonPages.isLatinReading("Betsu ni ii desu."))
        XCTAssertFalse(LessonPages.isLatinReading("He runs in the park every single day."))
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

        ## Example Sentences

        1. 走るつもりで靴を買った。

        はしるつもりでくつをかった。

        I bought shoes planning to run.

        2. A: 山へ行くの？

        B: 登るつもりで来た。
        A: やまへいくの？ B: のぼるつもりできた。
        Are you going to the mountain? I came to climb.

        JLPTsensei.com

        Page 3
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
        XCTAssertEqual(book.lessons[0].notes, ["Often used in speech."])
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
        XCTAssertEqual(ManualReader.level(title: "Ｎ１ 文法", pages: []), "N1")
        XCTAssertEqual(ManualReader.level(title: "N20 truc", pages: []), "")
    }

    // MARK: - Deux lectures

    private func token(_ surface: String, _ reading: String, _ pos: [String], at start: Int, lemma: String? = nil, form: String = "") -> MeCab.Token {
        MeCab.Token(surface: surface, range: NSRange(location: start, length: surface.utf16.count), reading: reading, lemma: lemma ?? surface, pos: pos, form: form)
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
        XCTAssertEqual(settled("ほとけ", heard: 3).words.map(\.reading), ["ほとけ"], "une lecture que le livre répète est la bonne")
        let odd = settled("ほとけ", heard: 1)
        XCTAssertTrue(odd.isUnusual && odd.words.isEmpty && odd.rubies.isEmpty, "pas de furigana peut-être faux")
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
        let next = book.reserving(rejected)
        XCTAssertEqual(next.reserved.count, 2)
        XCTAssertTrue(next.reserved.isDisjoint(with: next.rejected))
        XCTAssertTrue(Self.book(8, state: .plausible).reserving(StudyChoices()).reserved.isEmpty, "lecture inhabituelle : au cours seulement")
        XCTAssertTrue(Self.book(8, state: .doubtful).reserving(StudyChoices()).reserved.isEmpty)
    }

    func testCourseNeverShowsReserved() {
        let book = Self.book(9), choices = book.reserving(StudyChoices())
        let course = Set(book.examSentences(choices, reserved: false).map(\.key)), exam = Set(book.examSentences(choices, reserved: true).map(\.key))
        XCTAssertEqual(exam.count, 2)
        XCTAssertEqual(course.count, 7)
        XCTAssertTrue(course.isDisjoint(with: exam))
    }

    // MARK: - Disque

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
        old.rejected = ["a#1"]
        new.reserved = ["b#3"]
        try folder.save(Self.book(5, id: "ancien"))
        try folder.save(old, for: "ancien")
        try folder.save(Self.book(5, id: "nouveau"))
        try folder.save(new, for: "nouveau")
        try folder.move(from: "ancien", to: "nouveau")
        XCTAssertEqual(try folder.bookIds(), ["nouveau"])
        XCTAssertEqual(try folder.choices("nouveau").rejected, ["a#1"])
        XCTAssertEqual(try folder.choices("nouveau").reserved, ["b#3"])
        try folder.move(from: "absent", to: "nouveau")
    }

    func testExportThenImportAddsNothingTwice() throws {
        let mine = StudyFolder(work.appendingPathComponent("a")), other = StudyFolder(work.appendingPathComponent("b"))
        try mine.save(Self.book(5))
        var choices = StudyChoices()
        choices.rejected = ["l#2"]
        try mine.save(choices, for: "livre")
        try mine.save(ExamAttempt(level: "N2", mode: .exam, limit: nil, questions: []))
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
        XCTAssertEqual(try add("w1"), .init(added: 1, merged: 0, exams: 1))
        XCTAssertEqual(try add("w2"), .init(added: 0, merged: 1, exams: 0))
        XCTAssertEqual(try other.bookIds(), ["livre"])
        XCTAssertEqual(try other.choices("livre").rejected, ["l#2"])
        XCTAssertEqual(try other.attempts().count, 1)
        XCTAssertTrue(try other.progress().lessons["livre/l"]?.known == true)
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
        try folder.saveDraft(ExamAttempt(level: "N2", mode: .exam, limit: 60, questions: []))
        XCTAssertEqual(try folder.attempts().count, 0)
        XCTAssertEqual(try folder.draft()?.limit, 60)
        try folder.saveDraft(nil)
        XCTAssertNil(try folder.draft())
        try folder.saveDraft(nil)
    }
}

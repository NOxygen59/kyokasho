// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GRDB
import XCTest
@testable import StudyKit

final class StudyCatalogueTests: XCTestCase {
    private func catalogue() throws -> StudyCatalogue {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        try DatabaseQueue(path: url.path).write { db in
            // Mêmes tables que l'atelier, réduites à ce que l'app lit.
            try db.execute(sql: """
                CREATE TABLE axes(id INTEGER PRIMARY KEY, section TEXT, ordre INTEGER, nom_fr TEXT);
                CREATE TABLE listes(id INTEGER PRIMARY KEY, axe INTEGER, ordre INTEGER, nom_fr TEXT, niveau TEXT, nombre INTEGER, filtre INTEGER);
                CREATE TABLE fiches(id INTEGER PRIMARY KEY, type TEXT, ecriture TEXT, lecture TEXT, sens_fr TEXT, sens_en TEXT, niveau TEXT);
                CREATE TABLE elements(liste INTEGER, ordre INTEGER, fiche INTEGER, graphie TEXT, kana TEXT, fr TEXT, en TEXT);
                CREATE TABLE lecons(fiche INTEGER PRIMARY KEY, contenu TEXT);
                CREATE VIEW affichage AS SELECT e.liste, e.ordre, f.type, coalesce(e.graphie, f.ecriture) AS ecriture, coalesce(e.kana, f.lecture) AS lecture,
                    coalesce(e.fr, f.sens_fr) AS sens_fr, coalesce(e.en, f.sens_en) AS sens_en, f.niveau FROM elements e JOIN fiches f ON f.id = e.fiche;
                INSERT INTO axes VALUES (1, 'domaines', 2, 'Domaines'), (2, 'jlpt', 1, 'Vocabulaire JLPT'), (3, 'lecons', 3, 'Leçons');
                INSERT INTO listes VALUES (1, 1, 1, 'Cuisine', NULL, 2, 0), (2, 1, 2, 'Tous les mots', NULL, 9, 1), (3, 2, 1, 'Vocabulaire N5', 'N5', 1, 0), (4, 3, 1, 'Conversation', NULL, 1, 0);
                INSERT INTO fiches VALUES (1, 'mot', '白', 'しろ', 'blanc', 'white', 'N5'), (2, 'mot', 'カレー', 'カレー', 'curry', 'curry', NULL), (3, 'leçon', 'どこ', '', '', '', NULL);
                INSERT INTO elements VALUES (1, 1, 2, NULL, NULL, NULL, NULL), (1, 2, 1, '白', 'しろ', '', 'pig intestine'), (3, 1, 1, NULL, NULL, NULL, NULL), (4, 1, 3, NULL, NULL, NULL, NULL);
                INSERT INTO lecons VALUES (3, '{"titre":"どこ","francais":"","explication":"","lignes":[["どこですか。","Où est-ce ?"]],"mots":[["駅","えき","gare"]],"modeles":[["〜はどこですか。","Where is ...?",["駅はどこですか。"]]],"questions":[{"question":"どこ","reponses":["{駅|えき}","町"],"bonne":1,"explication":""}]}');
                """)
        }
        return try StudyCatalogue(url: url)
    }

    func testListsFollowTheFamiliesAndLeaveTheDirectoriesOut() throws {
        let lists = try catalogue().lists()
        XCTAssertEqual(lists.map(\.key), ["jlpt/Vocabulaire N5", "domaines/Cuisine", "lecons/Conversation"])
        XCTAssertEqual(lists.map(\.level), ["N5", "", ""])
    }

    func testTheSameWordIsFoundInEveryListButTheDirectories() throws {
        let found = try catalogue().marks(of: ["白"])
        XCTAssertEqual(found.mapValues { $0.map(\.ownSense) }, [1: ["pig intestine"], 3: [""]])
        XCTAssertEqual(try catalogue().marks(of: []), [:])
    }

    func testSearchGivesTheExactWordFirstAndNeverALesson() throws {
        let catalogue = try catalogue()
        XCTAssertEqual(try catalogue.search("カレー").map(\.word), ["カレー"])
        XCTAssertEqual(try catalogue.search("blan").map(\.word), ["白"])
        XCTAssertEqual(try catalogue.search("白").map(\.hasOwnSense), [false, true], "le sens courant d'abord, puis celui d'une seule liste, chacun avec sa carte")
        XCTAssertEqual(try catalogue.search("pig").map(\.hasOwnSense), [true])
        XCTAssertEqual(try catalogue.search("lanc").map(\.word), [], "pas au milieu d'un mot français")
        XCTAssertEqual(try catalogue.search("どこ").map(\.word), [])
        XCTAssertEqual(try catalogue.search("%").map(\.word), [])
    }

    func testALessonKeepsItsReadingsAndItsFrench() throws {
        let text = StudyCatalogue.RubyText("{教室|きょうしつ}で{学|まな}ぶ。")
        XCTAssertEqual(text.text, "教室で学ぶ。")
        XCTAssertEqual(text.rubies, [.init(start: 0, end: 2, reading: "きょうしつ"), .init(start: 3, end: 4, reading: "まな")])
        XCTAssertEqual(StudyCatalogue.RubyText("a {b").text, "a {b")

        let catalogue = try catalogue(), list = try XCTUnwrap(catalogue.lists().first { $0.section == "lecons" })
        let lesson = try XCTUnwrap(catalogue.lesson(list, 1))
        XCTAssertEqual(lesson.lines.map(\.french), ["Où est-ce ?"])
        XCTAssertEqual(lesson.words.map(\.word), ["駅"])
        XCTAssertEqual(lesson.models.first?.examples, ["駅はどこですか。"])
        XCTAssertEqual(lesson.questions.first?.choices.map(\.text), ["駅", "町"])
        XCTAssertEqual(lesson.questions.first?.answer, 1)
        XCTAssertNil(try catalogue.lesson(list, 2))
    }

    func testAPatternHasItsOwnCard() {
        XCTAssertEqual(StudyCatalogue.Mark(id: 1, word: "あの", reading: "", isGrammar: true).cardSense, "grammaire")
        XCTAssertEqual(StudyCatalogue.Mark(id: 1, word: "あの", reading: "").cardSense, "")
        XCTAssertEqual(StudyCatalogue.Mark(id: 1, word: "そう", reading: "", isGrammar: true, ownSense: "looks like").cardSense, "looks like")
    }

    func testAWordKeepsTheSenseOfItsList() throws {
        let catalogue = try catalogue(), lists = try catalogue.lists()
        let food = try catalogue.entries(lists[1], [2, 1])
        XCTAssertEqual(food.map(\.word), ["カレー", "白"])
        XCTAssertEqual(food.map(\.hasOwnSense), [false, true])
        XCTAssertEqual(food[1].french, "", "le français du sens courant ne passe pas pour celui de la liste")
        XCTAssertEqual(food[1].english, "pig intestine")
        XCTAssertEqual(try catalogue.entries(lists[0], [1]).map(\.french), ["blanc"])
        XCTAssertEqual(try catalogue.marks(lists[1]).map(\.level), ["", "N5"])
        XCTAssertEqual(try catalogue.marks(lists[1]).map(\.ownSense), ["", "pig intestine"], "sa carte n'est pas celle du sens courant")
    }
}

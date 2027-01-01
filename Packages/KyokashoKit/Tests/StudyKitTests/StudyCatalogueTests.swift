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
                CREATE VIEW affichage AS SELECT e.liste, e.ordre, f.type, coalesce(e.graphie, f.ecriture) AS ecriture, coalesce(e.kana, f.lecture) AS lecture,
                    coalesce(e.fr, f.sens_fr) AS sens_fr, coalesce(e.en, f.sens_en) AS sens_en, f.niveau FROM elements e JOIN fiches f ON f.id = e.fiche;
                INSERT INTO axes VALUES (1, 'domaines', 2, 'Domaines'), (2, 'jlpt', 1, 'Vocabulaire JLPT');
                INSERT INTO listes VALUES (1, 1, 1, 'Cuisine', NULL, 2, 0), (2, 1, 2, 'Tous les mots', NULL, 9, 1), (3, 2, 1, 'Vocabulaire N5', 'N5', 1, 0);
                INSERT INTO fiches VALUES (1, 'mot', '白', 'しろ', 'blanc', 'white', 'N5'), (2, 'mot', 'カレー', 'カレー', 'curry', 'curry', NULL);
                INSERT INTO elements VALUES (1, 1, 2, NULL, NULL, NULL, NULL), (1, 2, 1, '白', 'しろ', '', 'pig intestine'), (3, 1, 1, NULL, NULL, NULL, NULL);
                """)
        }
        return try StudyCatalogue(url: url)
    }

    func testListsFollowTheFamiliesAndLeaveTheDirectoriesOut() throws {
        let lists = try catalogue().lists()
        XCTAssertEqual(lists.map(\.key), ["jlpt/Vocabulaire N5", "domaines/Cuisine"])
        XCTAssertEqual(lists.map(\.level), ["N5", ""])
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
    }
}

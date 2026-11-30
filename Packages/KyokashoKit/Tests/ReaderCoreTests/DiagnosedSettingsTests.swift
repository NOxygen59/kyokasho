// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GRDB
@testable import ReaderCore
import XCTest

/// PLAN-DIAG-001 E3 tranche 4, sites 1 et 2 des cartes : réglages lus et écrits avec un repli visible, sur une vraie base.
final class DiagnosedSettingsTests: XCTestCase {
    struct Sample: Codable, Equatable { var retention = 0.9; var name = "défaut" }
    var db: AppDatabase!
    var events: [DiagnosticEvent] = []
    var report: AppDatabase.DiagnosticReport { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws { db = try AppDatabase.inMemory(); events = [] }

    func raw(_ json: String, key: String = "r") throws {
        try db.writer.write { try $0.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)", arguments: [key, json]) }
    }

    func cause(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch { let ns = error as NSError; return .systeme(domain: ns.domain, code: ns.code) }
        XCTFail("l'appel direct devait échouer"); return .aucune
    }

    func assertFallback(_ event: DiagnosticEvent?, _ step: String, cause: DiagnosticCause, file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, .cartes, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertNil(event.ref, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
    }

    func load() -> Sample { db.loadSetting(Sample.self, forKey: "r", default: Sample(), step: "cartes_reglages_illisibles", zone: .cartes, report: report) }

    func testMissingKeyIsSilentAndNominalValueIsRead() throws {
        XCTAssertEqual(load(), Sample())
        try db.setStoredValue(Sample(retention: 0.8, name: "gardé"), forKey: "r")
        XCTAssertEqual(load(), Sample(retention: 0.8, name: "gardé"), "valeur différente du défaut relue")
        XCTAssertTrue(events.isEmpty)
    }

    func testInvalidJSONOrNonObjectRootFallsBackAndEmits() throws {
        for json in ["pas du json", "[1, 2]"] {
            events = []
            try raw(json)
            let expected = try cause { try JSONDecoder().decode(Sample.self, from: Data(json.utf8)) }
            XCTAssertNil(try db.storedValue(Sample.self, forKey: "r"), "le chemin partagé reste tolérant")
            XCTAssertEqual(load(), Sample(), json)
            XCTAssertEqual(events.count, 1, json)
            assertFallback(events.first, "cartes_reglages_illisibles", cause: expected)
        }
    }

    func testSQLFailureFallsBackAndEmits() throws {
        try db.writer.write { try $0.execute(sql: "ALTER TABLE setting RENAME TO setting_cache") }
        let expected = try cause { try db.storedValueStrictly(Sample.self, forKey: "r") }
        XCTAssertEqual(load(), Sample())
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_reglages_illisibles", cause: expected)
    }

    /// Le décodage tolérant d'un type qui l'est reste tel quel : un objet partiellement compatible n'est pas une panne.
    struct Tolerant: Codable, Equatable {
        var retention = 0.9
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            retention = (try? c.decode(Double.self, forKey: .retention)) ?? 0.9
        }
    }

    func testPartiallyCompatibleObjectIsSilent() throws {
        try raw(#"{"retention": 0.75, "inconnu": true}"#)
        XCTAssertEqual(db.loadSetting(Tolerant.self, forKey: "r", default: Tolerant(), step: "cartes_reglages_illisibles",
                                      zone: .cartes, report: report).retention, 0.75)
        XCTAssertTrue(events.isEmpty)
    }

    func testSaveFailureKeepsTheOldValueAndEmits() throws {
        try db.setStoredValue(Sample(retention: 0.8, name: "ancien"), forKey: "r")
        try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE UPDATE ON setting BEGIN SELECT RAISE(ABORT, 'refus'); END") }
        let expected = try cause { try db.setStoredValue(Sample(retention: 0.7, name: "témoin"), forKey: "r") }
        db.saveSetting(Sample(retention: 0.6, name: "nouveau"), forKey: "r", step: "cartes_reglages_non_enregistres", zone: .cartes, report: report)
        XCTAssertEqual(try db.storedValue(Sample.self, forKey: "r"), Sample(retention: 0.8, name: "ancien"), "rien n'est écrit")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "cartes_reglages_non_enregistres", cause: expected)
    }

    func testNominalSaveIsSilent() throws {
        db.saveSetting(Sample(retention: 0.85, name: "écrit"), forKey: "r", step: "cartes_reglages_non_enregistres", zone: .cartes, report: report)
        XCTAssertEqual(try db.storedValue(Sample.self, forKey: "r"), Sample(retention: 0.85, name: "écrit"))
        XCTAssertTrue(events.isEmpty)
    }
}

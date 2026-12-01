// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@_spi(Testing) import DiagnosticKit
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
        do { _ = try body() } catch { let ns = error as NSError; return .systeme(domain: .test(ns.domain), code: ns.code) }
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

/// Tranche 5 : clés des dictionnaires (`dictionary.notebook`, `dictionary.profiles`), zone `dictionnaire`. Types au schéma
/// compatible : `Notebook` est un type de l'app, `DictionaryProfiles` est éprouvé avec son vrai type dans
/// `BackupIntegrationTests/DictionaryProfilesLoadTests`.
final class DictionarySettingsDiagnosticsTests: XCTestCase {
    /// Même forme JSON que `DictionaryModel.Notebook` (app) : listes d'objets `kind`, `expression`, `reading`.
    struct SavedEntryLike: Codable, Equatable { var kind: String; var expression: String; var reading: String }
    struct NotebookLike: Codable, Equatable { var saved: [SavedEntryLike] = []; var recent: [SavedEntryLike] = [] }

    func testEachDictionaryKey() throws {
        for (key, loadStep, saveStep) in [("dictionary.notebook", "dictionnaire_carnet_illisible", "dictionnaire_carnet_non_enregistre"),
                                          ("dictionary.profiles", "dictionnaire_profils_illisibles", "dictionnaire_profils_non_enregistres")] {
            let db = try AppDatabase.inMemory()
            var events: [DiagnosticEvent] = []
            func load() -> NotebookLike {
                // Étapes littérales (StaticString) choisies selon la clé.
                db.loadSetting(NotebookLike.self, forKey: key, default: NotebookLike(),
                               step: loadStep == "dictionnaire_carnet_illisible" ? "dictionnaire_carnet_illisible" : "dictionnaire_profils_illisibles",
                               zone: .dictionnaire, report: { events.append($0) })
            }
            func save(_ v: NotebookLike) {
                db.saveSetting(v, forKey: key,
                               step: saveStep == "dictionnaire_carnet_non_enregistre" ? "dictionnaire_carnet_non_enregistre" : "dictionnaire_profils_non_enregistres",
                               zone: .dictionnaire, report: { events.append($0) })
            }
            XCTAssertEqual(load(), NotebookLike(), "\(key) absent : défaut")
            let value = NotebookLike(saved: [.init(kind: "word", expression: "照明", reading: "しょうめい")],
                                     recent: [.init(kind: "kanji", expression: "部", reading: "")])
            try db.writer.write { try $0.execute(sql: "CREATE TABLE ecritures (n INTEGER); CREATE TRIGGER compte AFTER INSERT ON setting BEGIN INSERT INTO ecritures VALUES (1); END; CREATE TRIGGER compte_maj AFTER UPDATE ON setting BEGIN INSERT INTO ecritures VALUES (1); END") }
            save(value)
            XCTAssertEqual(try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM ecritures") }, 1, "\(key) : une seule écriture")
            XCTAssertEqual(load(), value, "\(key) : valeur discriminante relue")
            XCTAssertTrue(events.isEmpty)
            try db.writer.write { try $0.execute(sql: "UPDATE setting SET value = 'pas du json' WHERE key = ?", arguments: [key]) }
            var jsonCause = DiagnosticCause.aucune
            do { _ = try JSONDecoder().decode(NotebookLike.self, from: Data("pas du json".utf8)) } catch {
                jsonCause = .systeme(domain: .test((error as NSError).domain), code: (error as NSError).code)
            }
            XCTAssertEqual(load(), NotebookLike())
            try db.setStoredValue(value, forKey: key)
            try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE UPDATE ON setting BEGIN SELECT RAISE(ABORT, 'refus'); END") }
            var writeCause = DiagnosticCause.aucune
            do { try db.setStoredValue(NotebookLike(), forKey: key) } catch { writeCause = .systeme(domain: .test((error as NSError).domain), code: (error as NSError).code) }
            save(NotebookLike(saved: [.init(kind: "word", expression: "他", reading: "た")]))
            XCTAssertEqual(load(), value, "\(key) : ancienne valeur encore lisible")
            try db.writer.write { try $0.execute(sql: "DROP TRIGGER refus; ALTER TABLE setting RENAME TO setting_cache") }
            var sqlCause = DiagnosticCause.aucune
            do { _ = try db.storedValueStrictly(NotebookLike.self, forKey: key) } catch { sqlCause = .systeme(domain: .test((error as NSError).domain), code: (error as NSError).code) }
            XCTAssertEqual(load(), NotebookLike())
            XCTAssertEqual(events.map { $0.step.description }, [loadStep, saveStep, loadStep], key)
            XCTAssertEqual(events.map(\.cause), [jsonCause, writeCause, sqlCause], key)
            for e in events {
                XCTAssertEqual(e.zone, .dictionnaire); XCTAssertEqual(e.outcome, .repli); XCTAssertEqual(e.level, .erreur)
                XCTAssertNil(e.ref); XCTAssertNil(e.op); XCTAssertNil(e.parent); XCTAssertNil(e.durationMs); XCTAssertNil(e.memoryMB)
                XCTAssertTrue(e.counts.isEmpty)
            }
        }
    }
}

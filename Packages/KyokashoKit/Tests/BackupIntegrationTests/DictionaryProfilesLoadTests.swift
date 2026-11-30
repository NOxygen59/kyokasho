// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import ReaderCore
import XCTest

/// PLAN-DIAG-001 E3 tranche 5, sites 2 et 5 : vrais `DictionaryProfiles` sur `dictionary.profiles`.
final class DictionaryProfilesLoadTests: XCTestCase {
    func load(_ db: AppDatabase, _ emitted: inout Int) -> DictionaryProfiles {
        var count = 0
        let value = db.loadSetting(DictionaryProfiles.self, forKey: "dictionary.profiles", default: DictionaryProfiles(),
                                   step: "dictionnaire_profils_illisibles", zone: .dictionnaire, report: { _ in count += 1 })
        emitted += count
        return value
    }

    func testProfilesKeyAbsentNominalInvalidAndRefusedWrite() throws {
        let db = try AppDatabase.inMemory()
        var emitted = 0
        XCTAssertEqual(load(db, &emitted), DictionaryProfiles(), "absente : défaut")
        XCTAssertEqual(emitted, 0)
        var custom = DictionaryProfiles()
        custom.profiles.append(custom.profiles[0])
        custom.profiles[custom.profiles.count - 1].name = "Second profil"
        db.saveSetting(custom, forKey: "dictionary.profiles", step: "dictionnaire_profils_non_enregistres", zone: .dictionnaire,
                       report: { _ in emitted += 1 })
        XCTAssertEqual(load(db, &emitted), custom, "nominal non vide relu")
        XCTAssertEqual(emitted, 0)
        try db.writer.write { try $0.execute(sql: "UPDATE setting SET value = 'pas du json' WHERE key = 'dictionary.profiles'") }
        XCTAssertEqual(load(db, &emitted), DictionaryProfiles(), "JSON invalide : défaut")
        XCTAssertEqual(emitted, 1)
        try db.setStoredValue(custom, forKey: "dictionary.profiles")
        try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE UPDATE ON setting BEGIN SELECT RAISE(ABORT, 'refus'); END") }
        db.saveSetting(DictionaryProfiles(), forKey: "dictionary.profiles", step: "dictionnaire_profils_non_enregistres", zone: .dictionnaire,
                       report: { _ in emitted += 1 })
        XCTAssertEqual(emitted, 2, "écriture refusée : une ligne")
        XCTAssertEqual(load(db, &emitted), custom, "ancienne valeur relue")
    }
}

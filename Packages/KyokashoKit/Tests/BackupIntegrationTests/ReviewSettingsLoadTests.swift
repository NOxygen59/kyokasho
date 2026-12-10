// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import ReviewKit
import XCTest

/// PLAN-DIAG-001 E3 tranche 4, site 2 : `ReviewSettings` réel chargé par la lecture stricte sur `review.settings`. Un champ
/// connu de mauvais type garde son défaut, les autres sont gardés, sans repli ni réécriture.
final class ReviewSettingsLoadTests: XCTestCase {
    func testPartiallyInvalidReviewSettingsKeepValidFieldsSilently() throws {
        let db = try AppDatabase.inMemory()
        let json = #"{"retention": 0.8, "fuzz": "oui"}"#
        try db.writer.write { try $0.execute(sql: "INSERT INTO setting (key, value) VALUES ('review.settings', ?)", arguments: [json]) }
        var emitted = 0
        let loaded = db.loadSetting(ReviewSettings.self, forKey: "review.settings", default: ReviewSettings(),
                                    step: "cartes_reglages_illisibles", zone: .cartes, report: { _ in emitted += 1 })
        XCTAssertEqual(loaded.retention, 0.8, "valeur valide gardée")
        XCTAssertEqual(loaded.fuzz, ReviewSettings().fuzz, "défaut du seul champ invalide")
        XCTAssertEqual(emitted, 0, "silence")
        let stored = try db.writer.read { try String.fetchOne($0, sql: "SELECT value FROM setting WHERE key = 'review.settings'") }
        XCTAssertEqual(stored, json, "valeur brute non réécrite")
    }
}

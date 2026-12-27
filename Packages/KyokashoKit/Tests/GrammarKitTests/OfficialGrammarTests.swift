// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import GrammarKit

final class OfficialGrammarTests: XCTestCase {
    func testReadsSensesAndMarksThePattern() throws {
        let json = #"{"okage-de":[{"title":"〜おかげで","usage":"a","notes":"","style":"","forms":[{"form":"V","examples":["晴れた｛おかげで｝撮れた。","二"]},{"form":"N","examples":["｛あまりの｝人気｛に｝驚く"]}]}]}"#
        let sense = try XCTUnwrap(OfficialGrammar(Data(json.utf8))["okage-de"].first)
        XCTAssertEqual(sense.examples.map(\.text), ["晴れたおかげで撮れた。", "あまりの人気に驚く", "二"], "un exemple par construction d'abord")
        XCTAssertEqual(sense.examples.map(\.mark), [3..<7, 0..<7, nil])
        XCTAssertEqual(try OfficialGrammar(Data(json.utf8))["absente"], [])
    }
}

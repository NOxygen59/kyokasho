// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import GLMOCRKit

/// Revue des dangers du 17/12/2026, A2 : une lecture vide ou coupée ne remplace jamais celle de la page.
final class ReadingReplacementTests: XCTestCase {
    func testAnEmptyOrCutReadingNeverReplacesAnother() throws {
        func check(_ text: String, cut: Bool = false, antiLoop: Bool = false, replacing: Bool) throws -> String {
            try PageVLMReader.checked(text, cut: cut, antiLoop: antiLoop, replacing: replacing)
        }
        XCTAssertThrowsError(try check("texte", cut: true, replacing: true))
        XCTAssertThrowsError(try check(" \n", replacing: true))
        XCTAssertThrowsError(try check("texte", cut: true, antiLoop: true, replacing: false))
        XCTAssertEqual(try check("texte", replacing: true), "texte")
        // Première lecture : même coupée, elle vaut mieux que rien ; une page blanche reste vide.
        XCTAssertEqual(try check("texte", cut: true, replacing: false), "texte")
        XCTAssertEqual(try check("", replacing: false), "")
    }
}

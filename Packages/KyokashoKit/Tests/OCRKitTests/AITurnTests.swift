// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import OCRKit

/// Constats 1 et 5 de la vérification générale (vague 139).
final class AITurnTests: XCTestCase {
    func testAutomaticReadingWaitsForTheAnalysisOfAnotherBookOnly() {
        XCTAssertTrue(AITurn.scanWaits(documentId: "b", analyzing: "a", readsBook: false, earlierScan: false))
        XCTAssertFalse(AITurn.scanWaits(documentId: "b", analyzing: "b", readsBook: true, earlierScan: false))
        XCTAssertTrue(AITurn.scanWaits(documentId: "b", analyzing: "b", readsBook: false, earlierScan: false), "traduction du même livre : la lecture reprend après")
        XCTAssertFalse(AITurn.scanWaits(documentId: "b", analyzing: nil, readsBook: false, earlierScan: false), "analyse finie : l'attente aussi")
        XCTAssertTrue(AITurn.scanWaits(documentId: "b", analyzing: nil, readsBook: false, earlierScan: true))
    }

    func testAutomaticRereadNeverReplacesAModelAtWork() {
        let glm = URL(fileURLWithPath: "/m/glm", isDirectory: true), other = URL(fileURLWithPath: "/m/ovis", isDirectory: true)
        XCTAssertTrue(AITurn.rereadWaits(for: glm, loaded: other, loading: nil, inUse: true, readingBook: false))
        XCTAssertTrue(AITurn.rereadWaits(for: glm, loaded: nil, loading: other, inUse: true, readingBook: false))
        XCTAssertFalse(AITurn.rereadWaits(for: glm, loaded: other, loading: nil, inUse: false, readingBook: false), "chargé mais libre")
        XCTAssertFalse(AITurn.rereadWaits(for: glm, loaded: glm, loading: nil, inUse: true, readingBook: false))
        XCTAssertTrue(AITurn.rereadWaits(for: glm, loaded: other, loading: nil, inUse: false, readingBook: true), "entre deux pages")
    }

    func testStoppedReadingIsNotAFailure() {
        var count = ReadFailureCount()
        count.add(OCRError.engineFailed("x"), stopped: false)
        count.add(CancellationError(), stopped: false)
        count.add(OCRError.engineFailed("x"), stopped: true)
        XCTAssertEqual(count.pages, 1)
    }
}

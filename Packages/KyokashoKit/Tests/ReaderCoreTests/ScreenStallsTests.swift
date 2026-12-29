// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class ScreenStallsTests: XCTestCase {
    private func stalls(_ frames: [TimeInterval]) -> ScreenStalls {
        var stalls = ScreenStalls()
        for frame in frames { stalls.frame(at: frame) }
        return stalls
    }

    func testCountsOnlyGapsLongerThanAQuarterSecondAndKeepsTheWorst() {
        let seen = stalls([0, 0.016, 0.266, 0.576, 0.592, 1.092])
        XCTAssertEqual(seen.count, 2, "0,25 s pile ne compte pas")
        XCTAssertEqual(seen.worstMs, 500)
    }

    func testFirstFrameIsNotAStall() {
        XCTAssertEqual(stalls([1_000]).count, 0)
    }

    func testMonitorClosedThenReopenedIsNotAStallAndKeepsTheCount() {
        var seen = stalls([0, 0.4])
        seen.interrupt()
        seen.frame(at: 60)
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.worstMs, 400)
    }

    func testTimeInTheBackgroundIsNotAStall() {
        var seen = stalls([0])
        seen.isActive = false
        seen.frame(at: 0.1) // image pendant le passage en arrière-plan
        seen.isActive = true
        seen.frame(at: 3_600)
        seen.frame(at: 3_600.3)
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.worstMs, 300)
    }

    func testNothingIsCountedWhileInactive() {
        var seen = ScreenStalls()
        seen.isActive = false
        seen.frame(at: 0)
        seen.frame(at: 5)
        XCTAssertEqual(seen.count, 0)
    }

    func testStallJustOverTheThresholdCountsEvenWhenItRoundsDown() {
        var stalls = ScreenStalls()
        stalls.frame(at: 1)
        stalls.frame(at: 1.2504)
        XCTAssertEqual(stalls.count, 1)
        XCTAssertEqual(stalls.worstMs, 250)
    }
}

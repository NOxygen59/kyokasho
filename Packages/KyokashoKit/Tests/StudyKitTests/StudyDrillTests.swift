// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import StudyKit
import XCTest

final class StudyDrillTests: XCTestCase {
    func testEveryWordGoesThroughTheThreeSteps() {
        for _ in 0..<50 {
            var drill = StudyDrill([1, 2, 3, 4, 5]), seen: [StudyDrill.Step: [Int]] = [:], last: Int?
            while let step = drill.step, let id = drill.current {
                XCTAssertNotEqual(id, last, "le mot tout juste vu était redemandé")
                seen[step, default: []].append(id)
                last = id
                drill.pass()
            }
            XCTAssertEqual(seen[.discover], [1, 2, 3, 4, 5])
            XCTAssertEqual(seen[.meaning]?.sorted(), [1, 2, 3, 4, 5])
            XCTAssertEqual(seen[.japanese]?.sorted(), [1, 2, 3, 4, 5])
            XCTAssertEqual(drill.missed, [])
        }
    }

    func testAMissedWordComesBackAfterTwoOthers() {
        var drill = StudyDrill([1, 2, 3, 4], from: .meaning)
        let order = drill.queue
        drill.miss()
        XCTAssertEqual(drill.queue, [order[1], order[2], order[0], order[3]])
        XCTAssertEqual(drill.missed, [order[0]])
    }

    func testALoneWordCanBeMissedThenFound() {
        var drill = StudyDrill([7], from: .japanese)
        drill.miss()
        XCTAssertEqual(drill.current, 7)
        drill.pass()
        XCTAssertNil(drill.step)
        XCTAssertNil(drill.current)
        XCTAssertEqual(drill.missed, [7])
        // Un toucher de trop après la fin ne casse rien.
        drill.pass()
        drill.miss()
        XCTAssertNil(drill.step)
    }

    func testNothingToLearnIsOver() { XCTAssertNil(StudyDrill([]).step) }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class MonitorBreakdownTests: XCTestCase {
    func testSortedByCPUThenMemoryAndRestLast() {
        let lines = MonitorBreakdown.lines([
            .init(title: "Interface", cpu: 12),
            .init(title: "IA", detail: "Qwen3.5", memoryMB: 3400),
            .init(title: "OCR", cpu: 80),
        ], totalCPU: 120, footprintMB: 3600, restTitle: "Reste")
        XCTAssertEqual(lines.map(\.title), ["OCR", "Interface", "IA", "Reste"])
        XCTAssertEqual(lines.last?.cpu, 28)
        XCTAssertEqual(lines.last?.memoryMB, 200)
        XCTAssertTrue(lines.last?.memoryEstimated == true && lines.last?.isRest == true)
    }

    func testSameTitleMergedAndRestNeverNegative() {
        let lines = MonitorBreakdown.lines([
            .init(title: "OCR", cpu: 30),
            .init(title: "OCR", detail: "page 4", cpu: 40),
            .init(title: "Images de pages", memoryMB: 500, memoryEstimated: true),
        ], totalCPU: 50, footprintMB: 300, restTitle: "Reste")
        XCTAssertEqual(lines.first, .init(title: "OCR", detail: "page 4", cpu: 70, memoryMB: nil, memoryEstimated: false, isRest: false))
        XCTAssertEqual(lines.last?.cpu, 0)
        XCTAssertEqual(lines.last?.memoryMB, 0)
    }

    func testNoiseHiddenButCountedOutsideRest() {
        let lines = MonitorBreakdown.lines([.init(title: "Furigana", cpu: 0.5)], totalCPU: 10, footprintMB: 80, restTitle: "Reste")
        XCTAssertEqual(lines.map(\.title), ["Reste"])
        XCTAssertEqual(lines[0].cpu, 9.5)
    }
}

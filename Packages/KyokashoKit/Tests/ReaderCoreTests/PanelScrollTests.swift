// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class PanelScrollTests: XCTestCase {
    func testPointSousLesDoigtsGardeSaPlace() {
        XCTAssertEqual(PanelScroll.anchored(top: 94, css: 1706, zoom: 1, viewport: 300), 1500)
        XCTAssertEqual(PanelScroll.anchored(top: 94, css: 1706, zoom: 1.5, viewport: 300), 2353)
        XCTAssertEqual(PanelScroll.anchored(top: 94, css: 1606, zoom: 3, viewport: 200), 4712)
    }

    func testTexteSansFuriganaEntreUneEtTroisFois() {
        XCTAssertEqual(PanelScroll.textScale(start: 1, pinch: 1.52), 1.5, accuracy: 0.001)
        XCTAssertEqual(PanelScroll.textScale(start: 1.5, pinch: 0.2), 1)
        XCTAssertEqual(PanelScroll.textScale(start: 2, pinch: 4), 3)
    }

    func testDefilementBorneAuContenu() {
        XCTAssertEqual(PanelScroll.clamped(-50, content: 5374, viewport: 600, top: 0, bottom: 0), 0)
        XCTAssertEqual(PanelScroll.clamped(9000, content: 5374, viewport: 600, top: 0, bottom: 0), 4774)
        XCTAssertEqual(PanelScroll.clamped(80, content: 300, viewport: 600, top: 0, bottom: 0), 0)
    }
}

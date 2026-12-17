// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import GLMOCRKit
import XCTest

final class ReadingKitTests: XCTestCase {
    func testChosenKitThenFirstInstalled() {
        XCTAssertEqual(ReadingKit.pick("fast") { _ in true }, .fast)
        XCTAssertEqual(ReadingKit.pick(nil) { _ in true }, .auto)
        XCTAssertEqual(ReadingKit.pick("auto") { $0 == .ovis2 }, .ovis2, "mise à jour : l'ancien lecteur continue")
        XCTAssertNil(ReadingKit.pick("auto") { _ in false })
    }

    func testChosenTranslatorThenFirstInstalled() {
        XCTAssertEqual(PageTranslator.pick("qwen35chat4b") { _ in true }?.id, "qwen35chat4b")
        XCTAssertEqual(PageTranslator.pick(nil) { _ in true }?.id, "hymt3")
        XCTAssertEqual(PageTranslator.pick("qwen3vl4b") { $0.id == "qwen35chat4b" }?.id, "qwen35chat4b")
        XCTAssertNil(PageTranslator.pick("hymt3") { _ in false })
    }
}

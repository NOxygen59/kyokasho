// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import OCRKit

final class LoopRetryTests: XCTestCase {
    private var file: URL!

    override func setUpWithError() throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("loop-\(UUID().uuidString).md")
        try "ancienne lecture".write(to: file, atomically: true, encoding: .utf8)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    func testCleanTextReplacesTheOldOne() throws {
        XCTAssertTrue(try LoopRetry.replace(at: file, with: "# 第6課\n春になると桜の花が咲きます。"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# 第6課\n春になると桜の花が咲きます。")
    }

    func testLoopingOrEmptyTextKeepsTheOldBytes() throws {
        let before = try Data(contentsOf: file)
        for refused in [String(repeating: "天井の下地材", count: 30), "", " \n\t "] {
            XCTAssertFalse(try LoopRetry.replace(at: file, with: refused))
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
        // Jugé sur la forme que l'app lira.
        XCTAssertFalse(try LoopRetry.replace(at: file, with: "texte", normalize: { _ in String(repeating: "壁紙", count: 40) }))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testRefusedReadingLeavesItsTranslationsAlone() {
        let todo = LoopRetry.translations(looping: [4: ["fr"], 2: ["en"], 7: ["fr"]], reread: [4: ["fr", "en"], 5: []], kept: [7])
        XCTAssertEqual(todo.map { "\($0.page)\($0.language)" }, ["2en", "4en", "4fr"])
    }
}

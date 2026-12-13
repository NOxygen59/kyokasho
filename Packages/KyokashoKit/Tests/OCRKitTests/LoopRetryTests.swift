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

    /// Traductions de la page à côté de sa lecture, comme dans `Analysis/<livre>/`.
    func testTranslationsLeaveOnlyWithAGoodReading() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reading = folder.appendingPathComponent("ovisocr2-0.md"), fr = folder.appendingPathComponent("fr-0.md"), en = folder.appendingPathComponent("en-0.md")
        try "ancienne".write(to: reading, atomically: true, encoding: .utf8)
        try "page".write(to: fr, atomically: true, encoding: .utf8)
        func check(_ url: URL, _ text: String, line: UInt = #line) throws {
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text, line: line)
        }

        XCTAssertFalse(try LoopRetry.replace(at: reading, with: String(repeating: "天井の下地材", count: 30), dropping: [fr, en]))
        try check(reading, "ancienne"); try check(fr, "page")

        // Une traduction impossible à effacer (un dossier à sa place) : tout revient, rien n'est écrit.
        try FileManager.default.createDirectory(at: en, withIntermediateDirectories: false)
        XCTAssertThrowsError(try LoopRetry.replace(at: reading, with: "春になると桜の花が咲きます。", dropping: [fr, en]))
        try check(reading, "ancienne"); try check(fr, "page")
        try FileManager.default.removeItem(at: en)

        // Lecture impossible à écrire : la traduction revient.
        XCTAssertThrowsError(try LoopRetry.replace(at: folder.appendingPathComponent("absent/ovisocr2-0.md"), with: "春です。", dropping: [fr]))
        try check(fr, "page")

        XCTAssertTrue(try LoopRetry.replace(at: reading, with: "春です。", dropping: [fr, en]))
        try check(reading, "春です。")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fr.path))
    }

    func testRefusedReadingLeavesItsTranslationsAlone() {
        let todo = LoopRetry.translations(looping: [4: ["fr"], 2: ["en"], 7: ["fr"]], reread: [4: ["fr", "en"], 5: []], kept: [7])
        XCTAssertEqual(todo.map { "\($0.page)\($0.language)" }, ["2en", "4en", "4fr"])
    }
}

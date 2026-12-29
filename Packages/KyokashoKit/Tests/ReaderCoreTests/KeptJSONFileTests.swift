// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

/// Lexique personnel : un fichier illisible n'est jamais écrasé sans copie.
final class KeptJSONFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testMissingFileIsNotAnError() throws {
        let file = KeptJSONFile<[String]>(url: folder.appendingPathComponent("a/lexique.json"))
        XCTAssertNil(try file.load())
        try file.save(["野縁"])
        XCTAssertEqual(try file.load(), ["野縁"])
    }

    func testUnreadableFileIsCopiedBeforeTheFirstWrite() throws {
        let url = folder.appendingPathComponent("lexique.json")
        try Data("abîmé".utf8).write(to: url)
        let file = KeptJSONFile<[String]>(url: url)
        XCTAssertThrowsError(try file.load())
        try file.save(["un"], at: Date(timeIntervalSince1970: 7))
        try file.save(["deux"], at: Date(timeIntervalSince1970: 8))
        XCTAssertEqual(try file.load(), ["deux"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["lexique-illisible-7.json", "lexique.json"])
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("lexique-illisible-7.json"), encoding: .utf8), "abîmé")
    }

    /// Copie impossible : le fichier d'origine reste tel quel.
    func testNoCopyMeansNoWrite() throws {
        let url = folder.appendingPathComponent("lexique.json")
        try Data("abîmé".utf8).write(to: url)
        try Data().write(to: folder.appendingPathComponent("lexique-illisible-7.json"))
        let file = KeptJSONFile<[String]>(url: url)
        XCTAssertThrowsError(try file.load())
        XCTAssertThrowsError(try file.save(["un"], at: Date(timeIntervalSince1970: 7)))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "abîmé")
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class ExportFolderTests: XCTestCase {
    private var root: URL!
    private var folder: URL { root.appendingPathComponent("Exports", isDirectory: true) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ExportFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testNothingIsReplaced() throws {
        let file = try file("Livre.pdf", "un")
        try ExportFolder.keep([file], in: folder)
        try Data("deux".utf8).write(to: file)
        let kept = try ExportFolder.keep([file, file], in: folder)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["Livre 2.pdf", "Livre 3.pdf"])
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Livre.pdf"), encoding: .utf8), "un")
        XCTAssertEqual(try String(contentsOf: kept[0], encoding: .utf8), "deux")
    }

    func testFailedCopyLeavesOnlyWhatWasThere() throws {
        let first = try file("A.pdf", "a")
        try ExportFolder.keep([first], in: folder)
        XCTAssertThrowsError(try ExportFolder.keep([first, root.appendingPathComponent("absent.pdf")], in: folder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["A.pdf"])
    }
}

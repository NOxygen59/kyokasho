// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import GrammarKit

final class BookMatchesTests: XCTestCase {
    private var folder: URL!

    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("grammaire-\(UUID().uuidString)", isDirectory: true) }
    override func tearDownWithError() throws { if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) } }

    private func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    func testABookIsFoundAgainAtTheNextLaunch() throws {
        let match = GrammarBook.Match(point: "tai", sentence: "水を飲みたい。", range: NSRange(location: 2, length: 4))
        try BookMatches(rules: "149", stamp: "a", pages: [3: .init(text: "x", matches: [match]), 4: .init(text: "y", matches: [])]).save("livre", in: folder)
        let book = try XCTUnwrap(BookMatches.saved(in: folder, books: ["livre"], rules: "149")["livre"])
        XCTAssertEqual(book.stamp, "a")
        XCTAssertEqual(book.pages.keys.sorted(), [3, 4])
        XCTAssertEqual(book.pages[3]?.matches, [match])
    }

    func testOnlyABookReadWholeInItsPresentStateIsShown() {
        let books = ["lu": BookMatches(rules: "149", stamp: "a"), "changé": BookMatches(rules: "149", stamp: "a"),
                     "interrompu": BookMatches(rules: "149"), "inconnu": BookMatches(rules: "149")]
        XCTAssertEqual(Array(BookMatches.current(books, stamps: ["lu": "a", "changé": "b", "interrompu": "a"]).keys), ["lu"])
    }

    func testARemovedBookOtherRulesAndADamagedFileAreForgotten() throws {
        XCTAssertTrue(BookMatches.saved(in: folder, books: ["livre"], rules: "149").isEmpty, "première ouverture : pas encore de dossier")
        for id in ["livre", "retiré"] { try BookMatches(rules: "149", stamp: "a").save(id, in: folder) }
        try BookMatches(rules: "148", stamp: "a").save("ancien", in: folder)
        try Data("{".utf8).write(to: folder.appendingPathComponent("abîmé.json"))
        XCTAssertEqual(Array(BookMatches.saved(in: folder, books: ["livre", "ancien", "abîmé"], rules: "149").keys), ["livre"])
        XCTAssertEqual(try files(), ["livre.json"])
    }
}

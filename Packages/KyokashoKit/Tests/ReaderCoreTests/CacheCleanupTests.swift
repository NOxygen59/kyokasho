// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class CacheCleanupTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }

    func entry(_ folder: CacheCleanup.Folder, _ name: String, bytes: Int64 = 10, days: Double? = 40) -> CacheCleanup.Entry {
        .init(folder: folder, url: URL(fileURLWithPath: "/c/\(folder.rawValue)/\(name)"), bytes: bytes, date: days.map(ago))
    }
    func book(_ days: Double, reference: Bool = true, open: Bool = false) -> CacheCleanup.Book {
        .init(lastUse: ago(days), hasReference: reference, isOpen: open)
    }
    func removed(_ entries: [CacheCleanup.Entry], _ books: [String: CacheCleanup.Book]) -> [String] {
        CacheCleanup.removals(entries, books: books, now: now).map(\.entry.name).sorted()
    }

    func testUnusedBookLosesPreparedAndCleanedPagesButKeepsThumbnails() {
        let files = [entry(.equalized, "a-9-1.pdf"), entry(.equalized, "a-9-1.json"), entry(.sharpened, "a-0-color-v2.png"),
                     entry(.thumbnails, "a-0-400.jpg")]
        XCTAssertEqual(removed(files, ["a": book(31)]), ["a-0-color-v2.png", "a-9-1.json", "a-9-1.pdf"])
        XCTAssertEqual(removed(files, ["a": book(29)]), [])
    }

    /// Annotations : sans hauteur en base, le PDF préparé est le seul à la porter, même vieux et au-dessus du plafond.
    func testPreparedPagesWithoutReferenceAlwaysStay() {
        let files = [entry(.equalized, "a-9-1.pdf", bytes: 5 << 30), entry(.equalized, "a-9-1.json")]
        let books = ["a": book(400, reference: false), "b": book(1), "c": book(1), "d": book(1)]
        XCTAssertEqual(removed(files, books), [])
        XCTAssertTrue(CacheCleanup.manualKeeps("a-9-1.pdf", folder: "Equalized", books: books))
        XCTAssertTrue(CacheCleanup.manualKeeps("a-9-1.pdf", folder: "Equalized", books: nil), "base illisible")
        XCTAssertFalse(CacheCleanup.manualKeeps("a-9-1.pdf", folder: "Equalized", books: ["a": book(400)]))
        XCTAssertFalse(CacheCleanup.manualKeeps("a-9-1.pdf", folder: "Equalized", books: [:]), "livre supprimé")
        XCTAssertFalse(CacheCleanup.manualKeeps("a-9-1.pdf", folder: "tmp", books: nil))
    }

    func testOpenBookStays() {
        let books = ["a": book(400, open: true)]
        XCTAssertEqual(removed([entry(.equalized, "a-9-1.pdf", bytes: 5 << 30), entry(.sharpened, "a-0-color-v2.png")], books), [])
        XCTAssertTrue(CacheCleanup.manualKeeps("a-0-color-v2.png", folder: "Sharpened", books: books))
    }

    func testNothingToEqualizeMarkerStays() {
        XCTAssertEqual(removed([entry(.equalized, "a-9-1.json")], ["a": book(400)]), [])
    }

    /// E1 : un livre supprimé laissait sa copie préparée. Un identifiant qui en commence un autre n'est pas confondu.
    func testDeletedBookFilesGo() {
        let files = [entry(.equalized, "ab-9-1.pdf"), entry(.equalized, "ab-9-1.json"), entry(.sharpened, "ab-0-color-v2.png"),
                     entry(.thumbnails, "ab-0-400.jpg"), entry(.thumbnails, "a-0-400.jpg")]
        XCTAssertEqual(removed(files, ["a": book(1)]), ["ab-0-400.jpg", "ab-0-color-v2.png", "ab-9-1.json", "ab-9-1.pdf"])
    }

    func testLimitRemovesOldestFirstAndKeepsTheLastThree() {
        let gigabyte: Int64 = 1 << 30
        let books = ["a": book(20), "b": book(15), "c": book(10), "d": book(9), "e": book(8)]
        func files(_ size: Int64) -> [CacheCleanup.Entry] { books.keys.map { entry(.equalized, "\($0)-9-1.pdf", bytes: size) } }
        XCTAssertEqual(removed(files(gigabyte / 2), books), ["a-9-1.pdf"], "2,5 Go : un seul suffit")
        XCTAssertEqual(removed(files(gigabyte), books), ["a-9-1.pdf", "b-9-1.pdf"], "les trois derniers restent")
        XCTAssertEqual(removed(files(gigabyte / 4), books), [])
    }

    func testRecentOrUndatedFilesStay() {
        let files = [entry(.equalized, "a-9-1.pdf", days: 0.5), entry(.sharpened, "a-0-color-v2.png", days: nil),
                     entry(.thumbnails, "gone-0-400.jpg", days: 0.5), entry(.temporary, "Merge-\(UUID().uuidString)", days: 0.5),
                     entry(.sharpened, "a-1-color-v2.png", days: -3)]
        XCTAssertEqual(removed(files, ["a": book(400)]), [])
    }

    func testOnlyKnownTemporaryNamesGo() {
        let id = UUID().uuidString
        let known = ["Merge-\(id)", "PageEdit-\(id)", "apkg-\(id)"]
        let unknown = ["Mon livre.pdf", id, "Export", "BackupApp-\(id)", "KyokashoDiagnosticExport", "Merge-notes", "CFNetworkDownload_x.tmp"]
        XCTAssertEqual(removed((known + unknown).map { entry(.temporary, $0) }, [:]), known.sorted())
        XCTAssertEqual(removed([id, "Kyokasho.csv", "autre.txt"].map { entry(.export, $0) }, [:]), [id, "Kyokasho.csv"].sorted())
        XCTAssertEqual(removed([entry(.equalized, "x-1-2.sqlite"), entry(.thumbnails, "x.txt")], [:]), [])
    }

    func testDueOncePerDayAndAfterClockMovedBack() {
        XCTAssertTrue(CacheCleanup.isDue(last: nil, now: now))
        XCTAssertFalse(CacheCleanup.isDue(last: ago(0.9), now: now))
        XCTAssertTrue(CacheCleanup.isDue(last: ago(1), now: now))
        XCTAssertTrue(CacheCleanup.isDue(last: ago(-1), now: now))
    }

    func testOpeningMessage() {
        XCTAssertEqual(ReaderPreparation(hasReference: true, hasPreparedFile: false), .reloaded)
        XCTAssertEqual(ReaderPreparation(hasReference: false, hasPreparedFile: false), .first)
        XCTAssertEqual(ReaderPreparation(hasReference: true, hasPreparedFile: true), .usual)
    }
}

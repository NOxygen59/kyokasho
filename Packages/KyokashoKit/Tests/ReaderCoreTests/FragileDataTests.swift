// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import ReaderCore
import XCTest

final class FragileDataTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fm = FileManager.default

    override func setUpWithError() throws { try fm.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    func testFailedPackageCommitRollsBackAllFiles() throws {
        let pdf = root.appendingPathComponent("pdf"), analysis = root.appendingPathComponent("analysis")
        let report = root.appendingPathComponent("report"), drafts = root.appendingPathComponent("drafts")
        let source = root.appendingPathComponent("source"), reading = analysis.appendingPathComponent("reading")
        try fm.createDirectory(at: analysis, withIntermediateDirectories: false)
        for file in [pdf, reading, report, drafts] { try Data([1]).write(to: file) }
        try Data([2]).write(to: source)
        var reached = false
        XCTAssertThrowsError(try PackageExchange.install(pdf: pdf, analysis: analysis, report: report, drafts: drafts,
            source: source, readings: ["reading": source], newReport: nil, texts: [0: "new"], failure: { XCTFail("\($0)") }) {
                reached = true
                XCTAssertEqual(try Data(contentsOf: reading), Data([2]))
                XCTAssertFalse(self.fm.fileExists(atPath: report.path))
                throw CocoaError(.fileWriteOutOfSpace)
            })
        XCTAssertTrue(reached)
        for file in [pdf, reading, report, drafts] { XCTAssertEqual(try Data(contentsOf: file), Data([1])) }
    }

    func testFallbackBlocksBackupAndRestoreRequiresRawCopies() throws {
        let safety = root.appendingPathComponent("safety")
        try fm.createDirectory(at: root.appendingPathComponent("Review"), withIntermediateDirectories: false)
        for name in ["kyokasho.sqlite", "Review/review.sqlite", "Review/review.sqlite-wal"] {
            try Data([7]).write(to: root.appendingPathComponent(name))
        }
        for library in [true, false] {
            XCTAssertThrowsError(try BackupDatabaseGuard.protect(library: library, reviews: !library, dictionaries: true, restoring: false, root: root, safety: safety))
        }
        try BackupDatabaseGuard.protect(library: false, reviews: false, dictionaries: true, restoring: true, root: root, safety: safety)
        let folder = try XCTUnwrap(fm.contentsOfDirectory(at: safety, includingPropertiesForKeys: nil).first)
        for name in ["kyokasho.sqlite", "review.sqlite", "review.sqlite-wal"] {
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), Data([7]))
        }
        XCTAssertThrowsError(try BackupDatabaseGuard.protect(library: true, reviews: false, dictionaries: true, restoring: true, root: root,
                                                              safety: root.appendingPathComponent("kyokasho.sqlite")))
    }

    /// Restaurer efface tout le dossier : une base de dictionnaires qui ne s'ouvre pas est copiée avant, journaux compris.
    func testUnreadableDictionariesAreCopiedBeforeRestoreOnly() throws {
        let safety = root.appendingPathComponent("safety"), folder = root.appendingPathComponent("Dictionaries")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let names = ["dictionaries.sqlite", "dictionaries.sqlite-wal"]
        for name in names { try Data([9]).write(to: folder.appendingPathComponent(name)) }
        try BackupDatabaseGuard.protect(library: true, reviews: true, dictionaries: false, restoring: false, root: root, safety: safety)
        XCTAssertFalse(fm.fileExists(atPath: safety.path), "une sauvegarde ordinaire continue, sans copie")
        try BackupDatabaseGuard.protect(library: true, reviews: true, dictionaries: false, restoring: true, root: root, safety: safety)
        let copy = try XCTUnwrap(fm.contentsOfDirectory(at: safety, includingPropertiesForKeys: nil).first)
        for name in names { XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent(name)), Data([9])) }
        func protect() throws { try BackupDatabaseGuard.protect(library: true, reviews: true, dictionaries: false, restoring: true, root: root, safety: safety) }
        try protect()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: safety.path).count, 1, "même base : pas de deuxième copie")
        try Data([9, 9]).write(to: folder.appendingPathComponent(names[0]))
        try protect()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: safety.path).count, 2, "la base a changé : elle est copiée")
        // Copie abîmée, même taille et même date que l'original : elle ne dispense pas d'en faire une bonne.
        for copy in try fm.contentsOfDirectory(at: safety, includingPropertiesForKeys: nil) {
            let file = copy.appendingPathComponent(names[1]), date = try fm.attributesOfItem(atPath: file.path)[.modificationDate]
            try Data([8]).write(to: file)
            try fm.setAttributes([.modificationDate: XCTUnwrap(date)], ofItemAtPath: file.path)
        }
        try protect()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: safety.path).count, 3, "copie abîmée : une nouvelle est faite")
    }

    func testDraftReadFailureIsNotAnEmptyDocument() throws {
        let store = NoteDraftStore(folder: root)
        try fm.createDirectory(at: store.url(documentId: "a"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.checkedDrafts(documentId: "a"))
        XCTAssertThrowsError(try store.setDraft("", documentId: "a", page: 1))
    }

    func testFailedAdditionKeepsTextButNeverReplacesNewerDraft() throws {
        let store = NoteDraftStore(folder: root), db = try AppDatabase.inMemory()
        let note = PageComment(documentId: "a", pageIndex: 1, body: "old")
        XCTAssertThrowsError(try db.save(note))
        XCTAssertFalse(try store.finishAddition("old", note: note, database: db))
        XCTAssertEqual(store.draft(documentId: "a", page: 1), "old")
        try store.setDraft("new", documentId: "a", page: 1)
        XCTAssertFalse(try store.finishAddition("old", note: note, database: db))
        XCTAssertEqual(store.draft(documentId: "a", page: 1), "new")
    }

    func testFailedHighlightInsertRollsBackRemoval() throws {
        let db = try AppDatabase.inMemory()
        try db.save(LibraryDocument(id: "a", title: "A", originalFileName: "a.pdf", pageCount: 1, fileSize: 1))
        let old = Highlight(documentId: "a", pageIndex: 0, rects: [], color: .yellow, text: "old")
        let invalid = Highlight(documentId: "missing", pageIndex: 0, rects: [], color: .yellow, text: "new")
        try db.save(old)
        XCTAssertThrowsError(try db.applyHighlights(removing: [old], adding: [invalid]))
        XCTAssertEqual(try db.highlights(documentId: "a").map(\.id), [old.id])
    }

    /// Livre aux pages modifiées, même PDF sur Drive : seule la révision change, la mise à jour n'est pas refusée.
    func testSameDriveFileIsAcceptedWhenTheLocalPagesWereEdited() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fragile-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = DocumentStorage(root: root.appendingPathComponent("docs")), database = try AppDatabase.inMemory()
        try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("drive.pdf")
        try Data("pdf initial".utf8).write(to: source)
        let id = try DocumentImporter.sha256(of: source), edited = Data("pages modifiées".utf8)
        try edited.write(to: storage.url(for: id))
        try database.save(LibraryDocument(id: id, title: "A", originalFileName: "a.pdf", pageCount: 2, fileSize: 1))
        let kept = try DocumentImporter(storage: storage, database: database).replace(documentId: id, withFileAt: source, driveRevision: "r2")
        XCTAssertEqual(kept.driveRevision, "r2")
        XCTAssertEqual(try Data(contentsOf: storage.url(for: id)), edited)
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

/// Recette 1.3.2 (62), N1 : modifier le texte d'une note dans la liste.
final class NoteEditTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    func testEditChangesBodyAndDate() {
        let note = PageComment(documentId: "d", pageIndex: 3, body: "天井")
        let edited = note.editing(body: "  天井を張る \n", at: t)
        XCTAssertEqual(edited?.body, "天井を張る")
        XCTAssertEqual(edited?.updatedAt, t)
        XCTAssertEqual(edited?.id, note.id)
        XCTAssertEqual(edited?.createdAt, note.createdAt)
    }

    func testNoChangeOrEmptyTextIsRefused() {
        let note = PageComment(documentId: "d", pageIndex: 0, body: "a")
        XCTAssertNil(note.editing(body: "a "))
        XCTAssertNil(note.editing(body: "   "))
        var drawn = note
        drawn.drawing = Data([1])
        XCTAssertEqual(drawn.editing(body: "")?.body, "")
    }

    /// La liste de l'accueil ne lit pas les dessins : modifier le texte depuis elle ne doit pas les effacer.
    func testEditFromTheHomeListKeepsTheDrawing() throws {
        let db = try AppDatabase.inMemory()
        try db.save(LibraryDocument(id: "d", title: "D", originalFileName: "d.pdf", pageCount: 5, fileSize: 1))
        var note = PageComment(documentId: "d", pageIndex: 2, body: "天井")
        note.drawing = Data([1, 2])
        try db.save(note)
        try db.editNote(id: note.id, body: " 天井を張る ")
        var read = try XCTUnwrap(db.comments(documentId: "d").first)
        XCTAssertEqual(read.body, "天井を張る")
        XCTAssertEqual(read.drawing, Data([1, 2]))
        XCTAssertEqual(read.pageIndex, 2)
        // Note supprimée entre-temps : elle ne revient pas.
        try db.deleteComment(id: note.id)
        try db.editNote(id: note.id, body: "x")
        XCTAssertTrue(try db.comments(documentId: "d").isEmpty)
        // Texte vide sans dessin : refusé, l'ancien reste.
        read.drawing = nil
        try db.save(read)
        try db.editNote(id: note.id, body: "  ")
        XCTAssertEqual(try db.comments(documentId: "d").first?.body, "天井を張る")
    }
}

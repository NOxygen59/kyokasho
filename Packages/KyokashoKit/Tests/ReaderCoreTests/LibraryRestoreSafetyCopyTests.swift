// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GRDB
@testable import ReaderCore
import XCTest
import ZIPFoundation

/// R-3 : décision « copie de sécurité utilisable » sur de vraies sauvegardes synthétiques (dossier temporaire).
final class LibraryRestoreSafetyCopyTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-r3-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// Vraie sauvegarde (`LibraryBackup.write` vérifie elle-même l'archive), datée `day`, dans `folder`.
    func makeBackup(_ folder: URL, day: Int, content: String = "pdf") throws -> URL {
        let live = root.appendingPathComponent("live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: live.appendingPathComponent("kyokasho.sqlite").path)
        try queue.write { db in try db.execute(sql: "CREATE TABLE note (id INTEGER PRIMARY KEY)") }
        try Data(content.utf8).write(to: live.appendingPathComponent("a.pdf"))
        let source = LibraryBackup.Source(databases: [("kyokasho/kyokasho.sqlite", queue)], folders: [],
                                          files: [("documents/a.pdf", live.appendingPathComponent("a.pdf"))],
                                          counts: ["documents": 1], models: [])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(LibraryBackup.fileName(at: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400)))
        try LibraryBackup.write(source, to: url, appVersion: "test")
        return url
    }

    func sha(_ url: URL) throws -> String { try DocumentImporter.sha256(of: url) }

    func testCopyInTheChosenFolderWithTheVerifiedFingerprintIsReady() throws {
        let copy = try makeBackup(root.appendingPathComponent("choisi"), day: 1)
        XCTAssertTrue(LibraryRestore.safetyCopyIsReady(at: copy, inChosenFolder: true, expectedSHA256: try sha(copy)))
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: copy, inChosenFolder: true, expectedSHA256: nil), "empreinte absente")
    }

    /// Un autre fichier valide au même chemin (copie remplacée) n'est pas la copie vérifiée.
    func testSubstitutedValidBackupIsNotReady() throws {
        let folder = root.appendingPathComponent("choisi")
        let copy = try makeBackup(folder, day: 1)
        let verified = try sha(copy)
        let other = try makeBackup(root.appendingPathComponent("ailleurs"), day: 1, content: "autre état")
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: other, to: copy)
        XCTAssertTrue(LibraryBackup.isBackup(copy), "montage : reconnue comme sauvegarde")
        XCTAssertNotEqual(try sha(copy), verified)
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: copy, inChosenFolder: true, expectedSHA256: verified))
    }

    /// Zip au bon nom, avec une fiche illisible : `isBackup` l'accepte, l'empreinte le refuse.
    func testZipWithAnInvalidManifestIsNotReady() throws {
        let folder = root.appendingPathComponent("choisi")
        let copy = try makeBackup(folder, day: 1)
        let verified = try sha(copy)
        try FileManager.default.removeItem(at: copy)
        let archive = try Archive(url: copy, accessMode: .create)
        let bad = Data("pas une fiche".utf8)
        try archive.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(bad.count),
                             provider: { position, size in bad.subdata(in: Int(position)..<Int(position) + size) })
        XCTAssertTrue(LibraryBackup.isBackup(copy), "montage : isBackup seul l'accepterait")
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: copy, inChosenFolder: true, expectedSHA256: verified))
    }

    func testUnreadableCopyIsNotReady() throws {
        let folder = root.appendingPathComponent("choisi")
        let copy = try makeBackup(folder, day: 1)
        let verified = try sha(copy)
        XCTAssertEqual(chmod(copy.path, 0), 0)
        addTeardownBlock { XCTAssertEqual(chmod(copy.path, 0o644), 0) }
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: copy, inChosenFolder: true, expectedSHA256: verified))
    }

    /// Cas (a) : le signet ne se relisait plus, la copie est restée à partager.
    func testCopyLeftOutsideTheChosenFolderIsNotReady() throws {
        let copy = try makeBackup(root.appendingPathComponent("temporaire"), day: 1)
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: copy, inChosenFolder: false, expectedSHA256: try sha(copy)))
    }

    /// Cas (b) : la rotation qui suit la copie l'a retirée (archives au nom trié après elle).
    func testCopyRemovedByTheRotationIsNotReady() throws {
        let folder = root.appendingPathComponent("choisi")
        let fresh = try makeBackup(folder, day: 1)
        let verified = try sha(fresh)
        for day in 2...3 { _ = try makeBackup(folder, day: day) } // dates plus récentes (horloge faussée, autre appareil)
        let removed = try LibraryBackup.rotate(in: folder, keep: 2)
        XCTAssertEqual(removed.map(\.lastPathComponent), [fresh.lastPathComponent], "montage : la rotation retire bien la copie fraîche")
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: fresh, inChosenFolder: true, expectedSHA256: verified))
    }

    func testTruncatedOrForeignCopyIsNotReady() throws {
        let folder = root.appendingPathComponent("choisi")
        let truncated = try makeBackup(folder, day: 1)
        let verified = try sha(truncated)
        let bytes = try Data(contentsOf: truncated)
        try bytes.prefix(bytes.count / 2).write(to: truncated)
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: truncated, inChosenFolder: true, expectedSHA256: verified), "copie tronquée")
        let foreign = folder.appendingPathComponent(LibraryBackup.fileName(at: Date(timeIntervalSince1970: 1_900_000_000)))
        try Data("pas une sauvegarde".utf8).write(to: foreign)
        XCTAssertFalse(LibraryRestore.safetyCopyIsReady(at: foreign, inChosenFolder: true, expectedSHA256: verified), "fichier étranger au bon nom")
    }
}

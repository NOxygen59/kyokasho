// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
@testable import ReaderCore
import XCTest

/// D-7 : les dossiers de travail `BackupApp-<UUID>` des exécutions précédentes sont relevés puis retirés ; rien d'autre
/// du dossier temporaire n'est touché, et un dossier créé après le relevé survit. Tout se fait dans un dossier jetable.
final class BackupTemporaryPurgeTests: XCTestCase {
    var root: URL!
    var events: [DiagnosticEvent] = []
    var report: LibraryBackupHousekeeping.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-purge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        events = []
    }

    override func tearDown() {
        _ = chmod(root.path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: url.appendingPathComponent("Kyokasho.kyokashobackup"))
        return url
    }

    private func work() -> String { BackupTemporaryPurge.prefix + UUID().uuidString }
    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) }

    func testRemovesOnlyBackupWorkFolders() throws {
        let a = work(), b = work(), file = work()
        try folder(a)
        try folder(b)
        try Data("x".utf8).write(to: root.appendingPathComponent(file)) // fichier, pas dossier : gardé
        let kept = ["Export", "BackupWrite-\(UUID().uuidString)", "BackupApp-pas-un-uuid", "BackupApp-", "BackupAppX"]
        for name in kept { try folder(name) }

        let stale = BackupTemporaryPurge.leftovers(in: root, report: report)
        XCTAssertEqual(Set(stale.map(\.lastPathComponent)), [a, b])
        XCTAssertEqual(BackupTemporaryPurge.remove(stale, report: report), 2)

        XCTAssertFalse(exists(a))
        XCTAssertFalse(exists(b))
        for name in kept + [file] { XCTAssertTrue(exists(name), "\(name) gardé") }
        XCTAssertTrue(events.isEmpty)
    }

    func testFolderCreatedAfterTheSnapshotSurvives() throws {
        let old = work(), fresh = work()
        try folder(old)
        let stale = BackupTemporaryPurge.leftovers(in: root, report: report)
        try folder(fresh) // nouvelle sauvegarde lancée pendant la purge en arrière-plan
        XCTAssertEqual(BackupTemporaryPurge.remove(stale, report: report), 1)
        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(fresh))
    }

    func testMissingOrEmptyFolderIsSilent() throws {
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, report: report), [])
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root.appendingPathComponent("absent"), report: report), [])
        XCTAssertEqual(BackupTemporaryPurge.remove([root.appendingPathComponent(work())], report: report), 0, "déjà parti")
        XCTAssertTrue(events.isEmpty)
    }

    func testFailedRemovalKeepsFolderReportsAndContinues() throws {
        let stuck = work(), free = work()
        try folder(stuck)
        try folder(free)
        let removing: (URL) throws -> Void = { url in
            if url.lastPathComponent == stuck { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) }
            try FileManager.default.removeItem(at: url)
        }

        let stale = BackupTemporaryPurge.leftovers(in: root, report: report).sorted { $0.lastPathComponent == stuck && $1.lastPathComponent != stuck }
        XCTAssertEqual(BackupTemporaryPurge.remove(stale, remove: removing, report: report), 1, "seul le dossier retiré compte")

        XCTAssertTrue(exists(stuck))
        XCTAssertFalse(exists(free))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.step.description, "sauvegarde_temporaire_ancien_non_efface")
        XCTAssertEqual(events.first?.zone, .sauvegarde)
        XCTAssertEqual(events.first?.outcome, .repli)
        XCTAssertNil(events.first?.ref)
    }

    func testRealUnreadableFolderReportsAndListsNothing() throws {
        try folder(work())
        XCTAssertEqual(chmod(root.path, 0o300), 0, "lecture retirée")
        let stale = BackupTemporaryPurge.leftovers(in: root, report: report)
        XCTAssertEqual(chmod(root.path, 0o755), 0, "droits rétablis")
        XCTAssertEqual(stale, [])
        XCTAssertEqual(events.map(\.step.description), ["sauvegarde_temporaire_liste_illisible"])
    }
}

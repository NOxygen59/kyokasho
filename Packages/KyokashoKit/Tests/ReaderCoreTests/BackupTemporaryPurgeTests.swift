// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
@testable import ReaderCore
import XCTest

/// D-7 : les dossiers de travail `BackupApp-*` laissés par une sauvegarde (copie à partager, arrêt de l'app) sont
/// purgés ; rien d'autre du dossier temporaire n'est touché. Tout se fait dans un dossier jetable.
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

    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: url.appendingPathComponent("Kyokasho.kyokashobackup"))
        return url
    }

    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) }

    func testRemovesOnlyBackupWorkFolders() throws {
        _ = try folder("BackupApp-A")
        _ = try folder("BackupApp-B")
        _ = try folder("Export")
        _ = try folder("BackupWrite-C") // dossier de ReaderCore, pas de l'app : hors périmètre
        _ = try folder("BackupAppSansTiret")
        try Data("x".utf8).write(to: root.appendingPathComponent("voisin.txt"))

        XCTAssertEqual(BackupTemporaryPurge.purge(in: root, report: report), 2)

        XCTAssertFalse(exists("BackupApp-A"))
        XCTAssertFalse(exists("BackupApp-B"))
        for kept in ["Export", "BackupWrite-C", "BackupAppSansTiret", "voisin.txt"] {
            XCTAssertTrue(exists(kept), "\(kept) gardé")
        }
        XCTAssertTrue(events.isEmpty)
    }

    func testMissingOrEmptyFolderIsSilent() throws {
        XCTAssertEqual(BackupTemporaryPurge.purge(in: root, report: report), 0)
        XCTAssertEqual(BackupTemporaryPurge.purge(in: root.appendingPathComponent("absent"), report: report), 0)
        XCTAssertTrue(events.isEmpty)
    }

    func testFailedRemovalKeepsFolderAndReportsFallback() throws {
        let stuck = try folder("BackupApp-Bloque")
        _ = try folder("BackupApp-Libre")
        let removing: (URL) throws -> Void = { url in
            if url.lastPathComponent == stuck.lastPathComponent { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) }
            try FileManager.default.removeItem(at: url)
        }

        XCTAssertEqual(BackupTemporaryPurge.purge(in: root, remove: removing, report: report), 1, "seul le dossier retiré compte")

        XCTAssertTrue(exists("BackupApp-Bloque"))
        XCTAssertFalse(exists("BackupApp-Libre"))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.step.description, "sauvegarde_temporaire_ancien_non_efface")
        XCTAssertEqual(events.first?.zone, .sauvegarde)
        XCTAssertEqual(events.first?.outcome, .repli)
        XCTAssertNil(events.first?.ref)
    }

    func testUnreadableFolderReportsOnce() throws {
        let failing: (URL) throws -> [URL] = { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError) }
        XCTAssertEqual(BackupTemporaryPurge.purge(in: root, list: failing, report: report), 0)
        XCTAssertEqual(events.map(\.step.description), ["sauvegarde_temporaire_liste_illisible"])
    }

    func testRealUnreadableFolderReportsAndRemovesNothing() throws {
        _ = try folder("BackupApp-A")
        XCTAssertEqual(chmod(root.path, 0o300), 0, "lecture retirée")
        XCTAssertEqual(BackupTemporaryPurge.purge(in: root, report: report), 0)
        XCTAssertEqual(chmod(root.path, 0o755), 0, "droits rétablis")
        XCTAssertTrue(exists("BackupApp-A"))
        XCTAssertEqual(events.map(\.step.description), ["sauvegarde_temporaire_liste_illisible"])
    }
}

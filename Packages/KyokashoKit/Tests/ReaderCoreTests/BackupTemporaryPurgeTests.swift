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
    /// Un jour après maintenant : tout dossier créé par le test a l'âge requis.
    private let later = Date().addingTimeInterval(BackupTemporaryPurge.minimumAge + 60)
    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) }

    func testRemovesOnlyBackupWorkFolders() throws {
        let a = work(), b = work(), file = work()
        try folder(a)
        try folder(b)
        try Data("x".utf8).write(to: root.appendingPathComponent(file)) // fichier, pas dossier : gardé
        let kept = ["Export", "BackupWrite-\(UUID().uuidString)", "BackupApp-pas-un-uuid", "BackupApp-", "BackupAppX"]
        for name in kept { try folder(name) }

        let stale = BackupTemporaryPurge.leftovers(in: root, now: later, report: report)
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
        let stale = BackupTemporaryPurge.leftovers(in: root, now: later, report: report)
        try folder(fresh) // nouvelle sauvegarde lancée pendant la purge en arrière-plan
        XCTAssertEqual(BackupTemporaryPurge.remove(stale, report: report), 1)
        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(fresh))
    }

    func testMissingOrEmptyFolderIsSilent() throws {
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: later, report: report), [])
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root.appendingPathComponent("absent"), now: later, report: report), [])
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

        let stale = BackupTemporaryPurge.leftovers(in: root, now: later, report: report).sorted { $0.lastPathComponent == stuck && $1.lastPathComponent != stuck }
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
        let stale = BackupTemporaryPurge.leftovers(in: root, now: later, report: report)
        XCTAssertEqual(chmod(root.path, 0o755), 0, "droits rétablis")
        XCTAssertEqual(stale, [])
        XCTAssertEqual(events.map(\.step.description), ["sauvegarde_temporaire_liste_illisible"])
    }

    func testRecentFolderIsKeptUntilItIsOldEnough() throws {
        let shared = work()
        let url = try folder(shared)
        let made = Date()
        try FileManager.default.setAttributes([.modificationDate: made], ofItemAtPath: url.path)
        let justUnder = made.addingTimeInterval(BackupTemporaryPurge.minimumAge - 1)
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: justUnder, report: report), [], "partage peut-être en cours")
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: made.addingTimeInterval(BackupTemporaryPurge.minimumAge), report: report)
            .map(\.lastPathComponent), [shared])
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: made.addingTimeInterval(-60), report: report), [], "date future : gardé")
        XCTAssertTrue(events.isEmpty)
    }

    func testUnreadableOrMissingDateKeepsFolder() throws {
        try folder(work())
        let failing: (URL) throws -> Date? = { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError) }
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: later, modified: failing, report: report), [])
        XCTAssertEqual(events.map(\.step.description), ["sauvegarde_temporaire_date_illisible"])
        events = []
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: later, modified: { _ in nil }, report: report), [])
        XCTAssertTrue(events.isEmpty)
    }

    /// Cas du passage 3 : archive créée il y a plus de 24 h, feuille fermée juste avant la relance → gardée ; un
    /// dossier de travail non utilisé du même âge part.
    func testSharedArchiveMarkedAtSheetCloseSurvivesWhileUnmarkedSameAgeGoes() throws {
        let shared = work(), abandoned = work()
        let old = Date().addingTimeInterval(-2 * BackupTemporaryPurge.minimumAge)
        for name in [shared, abandoned] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: try folder(name).path)
        }
        let closed = Date()
        BackupTemporaryPurge.markUsed(root.appendingPathComponent(shared), now: closed, report: report)

        let relaunch = closed.addingTimeInterval(60)
        XCTAssertEqual(BackupTemporaryPurge.leftovers(in: root, now: relaunch, report: report).map(\.lastPathComponent), [abandoned])
        let dayAfter = closed.addingTimeInterval(BackupTemporaryPurge.minimumAge)
        XCTAssertEqual(Set(BackupTemporaryPurge.leftovers(in: root, now: dayAfter, report: report).map(\.lastPathComponent)), [shared, abandoned])
        XCTAssertTrue(events.isEmpty)
    }

    func testMarkUsedIgnoresOtherFoldersAndReportsFailure() throws {
        var calls = 0
        BackupTemporaryPurge.markUsed(root.appendingPathComponent("Export"), setDate: { _, _ in calls += 1 }, report: report)
        XCTAssertEqual(calls, 0, "hors BackupApp-<UUID> : rien")
        BackupTemporaryPurge.markUsed(root.appendingPathComponent(work()), report: report)
        XCTAssertTrue(events.isEmpty, "déjà parti : silence")
        BackupTemporaryPurge.markUsed(root.appendingPathComponent(work()),
                                      setDate: { _, _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) },
                                      report: report)
        XCTAssertEqual(events.map(\.step.description), ["sauvegarde_temporaire_date_non_rafraichie"])
    }
}

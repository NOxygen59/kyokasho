// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GRDB
@testable import ReaderCore
import XCTest
import ZIPFoundation

/// PLAN-DIAG-001 E3 tranche 2 (inventaire `E3-T2-INVENTAIRE-BACKUP-v2.md`, AV-DIAG-004) : chaque opération annexe de la
/// sauvegarde garde son repli, émet un événement complet sur une vraie erreur et se tait sur une absence normale.
/// Tout se fait dans un dossier temporaire (aucune bibliothèque réelle).
final class LibraryBackupHousekeepingTests: XCTestCase {
    var root: URL!
    var events: [DiagnosticEvent] = []
    var report: LibraryBackupHousekeeping.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-housekeeping-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        events = []
    }

    override func tearDown() {
        chmod(root.path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }

    func cocoa(_ code: Int) -> NSError { NSError(domain: NSCocoaErrorDomain, code: code) }

    /// Tous les champs d'un repli de la tranche : étape, niveau, zone, issue, cause attendue, rien d'autre.
    func assertFallback(_ event: DiagnosticEvent?, _ step: String, cause: DiagnosticCause,
                        file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, .sauvegarde, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertNil(event.ref, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
    }

    /// Erreur réellement renvoyée par `body` (nil s'il réussit) : la cause attendue s'établit sans passer par l'assistant.
    func thrown(_ body: () throws -> Any?) -> Error? {
        do { _ = try body(); return nil } catch { return error }
    }

    /// Dossier dont on retire les droits ; retour de `chmod` vérifié, rétablissement par l'appelant (`defer`).
    func lock(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, 0o500), 0, "écriture retirée", file: file, line: line)
    }
    func lockAll(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, 0), 0, "droits retirés", file: file, line: line)
    }
    func unlock(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, 0o755), 0, "droits rétablis", file: file, line: line)
    }

    // MARK: - Règle d'absence (AV4-02)

    func testMissingFileRuleLooksOnlyAtTheTopLevelError() {
        XCTAssertTrue(DiagnosticFileError.isMissing(cocoa(NSFileNoSuchFileError)))
        XCTAssertTrue(DiagnosticFileError.isMissing(cocoa(NSFileReadNoSuchFileError)))
        XCTAssertTrue(DiagnosticFileError.isMissing(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))))
        for code in [NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileReadUnknownError] {
            XCTAssertFalse(DiagnosticFileError.isMissing(cocoa(code)), "\(code)")
        }
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))])
        XCTAssertFalse(DiagnosticFileError.isMissing(wrapped))
        XCTAssertFalse(DiagnosticFileError.isMissing(NSError(domain: "Autre.Domaine", code: NSFileNoSuchFileError)))
    }

    /// Relevé Foundation isolé sur les API exactes de la tranche (domaine et code de premier niveau, classement).
    func testFoundationCodesForTheBackupAPIs() throws {
        let locked = root.appendingPathComponent("verrou")
        let inside = locked.appendingPathComponent("f")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside)
        let missing = root.appendingPathComponent("absent")
        func observe(_ body: () throws -> Any?) -> String? {
            thrown(body).map { let ns = $0 as NSError; return "\(ns.domain) \(ns.code) \(DiagnosticFileError.isMissing($0) ? "absent" : "panne")" }
        }
        let fm = FileManager.default
        XCTAssertEqual(observe { try fm.contentsOfDirectory(atPath: missing.path) }, "\(NSCocoaErrorDomain) 260 absent")
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: missing, includingPropertiesForKeys: nil) }, "\(NSCocoaErrorDomain) 260 absent")
        XCTAssertEqual(observe { try fm.removeItem(at: missing) }, "\(NSCocoaErrorDomain) 4 absent")
        lockAll(locked)
        defer { unlock(locked) }
        XCTAssertEqual(observe { try fm.contentsOfDirectory(atPath: locked.path) }, "\(NSCocoaErrorDomain) 257 panne")
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: locked, includingPropertiesForKeys: nil) }, "\(NSCocoaErrorDomain) 257 panne")
        XCTAssertEqual(observe { try fm.removeItem(at: inside) }, "\(NSCocoaErrorDomain) 513 panne")
    }

    // MARK: - Sites 1 et 2 : signet (plafonnés)

    func testSite1CorruptBookmarkResolvesToNilAndIsCapped() throws {
        let filter = DiagnosticOnceFilter()
        let corrupt = Data("pas un signet".utf8)
        var resolveCalls = 0, made = 0, stored = 0
        let resolve: (Data, inout Bool) throws -> URL = { data, stale in
            resolveCalls += 1
            return try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) // vrai appel Foundation
        }
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown {
            var stale = false
            return try URL(resolvingBookmarkData: corrupt, bookmarkDataIsStale: &stale)
        }))
        for _ in 0..<2 {
            XCTAssertNil(LibraryBackupHousekeeping.resolveFolder(bookmark: corrupt, resolve: resolve,
                                                                 makeBookmark: { _ in made += 1; return Data() },
                                                                 store: { _ in stored += 1 }, filter: filter, report: report))
        }
        XCTAssertEqual(resolveCalls, 2)
        XCTAssertEqual(made, 0, "pas de renouvellement")
        XCTAssertEqual(stored, 0, "pas d'écriture")
        XCTAssertEqual(events.count, 1, "même cause répétée : une émission par lancement")
        assertFallback(events.first, "sauvegarde_signet_illisible", cause: expected)
        filter.reset()
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: corrupt, resolve: resolve, store: { _ in }, filter: filter, report: report)
        XCTAssertEqual(events.count, 2, "lancement neuf : réémission")
    }

    func testSite1ValidBookmarkIsSilentAndRepairNeedsNoReset() throws {
        let filter = DiagnosticOnceFilter()
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data("pas un signet".utf8), store: { _ in }, filter: filter, report: report)
        XCTAssertEqual(events.count, 1)
        let folder = root.appendingPathComponent("dossier")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let valid = try folder.bookmarkData()
        var stored = 0
        let url = LibraryBackupHousekeeping.resolveFolder(bookmark: valid, store: { _ in stored += 1 }, filter: filter, report: report)
        XCTAssertEqual(url?.standardizedFileURL.resolvingSymlinksInPath(), folder.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertEqual(stored, 0, "non périmé : rien d'écrit")
        XCTAssertEqual(events.count, 1, "réparé, sans remise à zéro : aucune nouvelle émission")
    }

    func testSite2StaleRefreshFailureKeepsTheURLAndTheStoredBookmark() {
        let filter = DiagnosticOnceFilter()
        let url = root.appendingPathComponent("dossier")
        var stored: [Data] = []
        var made = 0
        var code = NSFileReadUnknownError
        let stale: (Data, inout Bool) throws -> URL = { _, isStale in isStale = true; return url }
        let failing: (URL) throws -> Data = { _ in made += 1; throw self.cocoa(code) }
        for _ in 0..<2 {
            XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: stale, makeBookmark: failing,
                                                                   store: { stored.append($0) }, filter: filter, report: report), url)
        }
        XCTAssertEqual(made, 2)
        XCTAssertTrue(stored.isEmpty, "ancien signet gardé")
        code = NSFileReadNoPermissionError
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: stale, makeBookmark: failing,
                                                    store: { stored.append($0) }, filter: filter, report: report)
        XCTAssertEqual(made, 3)
        XCTAssertEqual(events.count, 2, "même cause : une ; cause distincte : une autre")
        assertFallback(events.first, "sauvegarde_signet_non_rafraichi", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError))
        assertFallback(events.last, "sauvegarde_signet_non_rafraichi", cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError))
        filter.reset()
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: stale, makeBookmark: failing,
                                                    store: { stored.append($0) }, filter: filter, report: report)
        XCTAssertEqual(events.count, 3, "lancement neuf : réémission")
        let fresh = Data([9, 9])
        XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: stale, makeBookmark: { _ in fresh },
                                                               store: { stored.append($0) }, filter: filter, report: report), url)
        XCTAssertEqual(stored, [fresh], "renouvelé : rangé une fois")
        XCTAssertEqual(events.count, 3, "réparé : silence")
    }

    func testSite2NotStaleNeverRefreshes() {
        var made = 0, stored = 0
        let url = root.appendingPathComponent("dossier")
        XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, _ in url },
                                                               makeBookmark: { _ in made += 1; return Data() },
                                                               store: { _ in stored += 1 }, filter: DiagnosticOnceFilter(), report: report), url)
        XCTAssertEqual(made, 0)
        XCTAssertEqual(stored, 0)
        XCTAssertTrue(events.isEmpty)
    }

    /// Les deux étapes plafonnées ne se suppriment pas entre elles pour une même cause, et la clé admise est celle de
    /// l'événement émis.
    func testSignetStepsAreIndependentForTheSameCause() {
        let filter = DiagnosticOnceFilter()
        let error = cocoa(NSFileReadUnknownError)
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, _ in throw error }, store: { _ in },
                                                    filter: filter, report: report)
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, stale in stale = true; return self.root },
                                                    makeBookmark: { _ in throw error }, store: { _ in }, filter: filter, report: report)
        XCTAssertEqual(events.map { $0.step.description }, ["sauvegarde_signet_illisible", "sauvegarde_signet_non_rafraichi"])
        for event in events { XCTAssertFalse(filter.admit(event.step, event.cause), "clé admise = étape et cause de l'événement") }
    }

    // MARK: - Site 3 : comptage

    func testSite3CountsExactlyAndFallsBackToZeroOnARealError() throws {
        let queue = try DatabaseQueue(path: root.appendingPathComponent("b.sqlite").path)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE note (id INTEGER PRIMARY KEY)")
            try db.execute(sql: "CREATE TABLE vide (id INTEGER PRIMARY KEY)")
            try db.execute(sql: "INSERT INTO note DEFAULT VALUES; INSERT INTO note DEFAULT VALUES; INSERT INTO note DEFAULT VALUES")
        }
        XCTAssertEqual(LibraryBackupHousekeeping.count(queue, table: "note", report: report), 3, "passage prouvé : compte exact")
        XCTAssertEqual(LibraryBackupHousekeeping.count(queue, table: "vide", report: report), 0)
        XCTAssertTrue(events.isEmpty, "table remplie ou vide : silence")
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM absente") } }))
        XCTAssertEqual(LibraryBackupHousekeeping.count(queue, table: "absente", report: report), 0)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "sauvegarde_comptage", cause: expected)
    }

    // MARK: - Site 4 : liste des modèles

    func testSite4ModelNames() throws {
        let models = root.appendingPathComponent("Models")
        var calls = 0
        let counting: (String) throws -> [String] = { calls += 1; return try FileManager.default.contentsOfDirectory(atPath: $0) }
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, list: counting, report: report), [])
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(events.isEmpty, "dossier absent : silence")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, report: report), [], "vide, pas absent")
        for name in ["zeta", "Ovis", ".DS_Store", "alpha"] {
            try FileManager.default.createDirectory(at: models.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, report: report), ["Ovis", "alpha", "zeta"], "triés, sans cachés")
        XCTAssertTrue(events.isEmpty)
        lockAll(models)
        defer { unlock(models) }
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.contentsOfDirectory(atPath: models.path) }))
        XCTAssertEqual(expected, .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError), "refus réel constaté")
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, report: report), [])
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "sauvegarde_liste_modeles", cause: expected)
    }

    // MARK: - Sites 5, 6, 8, 9, 10 : dossiers temporaires

    static let temporarySteps: [StaticString] = [
        "sauvegarde_temporaire_non_efface_echec", "sauvegarde_temporaire_non_efface",
        "restauration_preparation_non_effacee_ouverture", "restauration_preparation_non_effacee_confirmation",
        "restauration_preparation_non_effacee_abandon",
    ]

    func testTemporaryRemovalMatrixForEachStep() throws {
        for step in Self.temporarySteps {
            events = []
            let parent = root.appendingPathComponent(UUID().uuidString)
            let target = parent.appendingPathComponent("travail")
            let neighbour = parent.appendingPathComponent("voisin.txt")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try Data("témoin".utf8).write(to: target.appendingPathComponent("octets.bin"))
            try Data("voisin".utf8).write(to: neighbour)
            var calls = 0
            let counting: (URL) throws -> Void = { calls += 1; try FileManager.default.removeItem(at: $0) }
            // Panne réelle : le dossier cible (parent du fichier témoin) n'accepte plus d'écriture, son contenu ne peut
            // pas partir. La cause attendue est relevée sur une copie jumelle, pour ne pas toucher au témoin.
            let twin = parent.appendingPathComponent("jumeau")
            try FileManager.default.createDirectory(at: twin, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: twin.appendingPathComponent("octets.bin"))
            lock(twin)
            let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.removeItem(at: twin) }))
            unlock(twin)
            try FileManager.default.removeItem(at: twin)
            lock(target)
            LibraryBackupHousekeeping.removeTemporary(target, step: step, remove: counting, report: report)
            unlock(target)
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("octets.bin")), Data("témoin".utf8), "\(step) : dossier gardé")
            XCTAssertEqual(events.count, 1, "\(step)")
            assertFallback(events.first, step.description, cause: expected)
            // Succès : retiré, voisin intact, silence.
            events = []
            LibraryBackupHousekeeping.removeTemporary(target, step: step, remove: counting, report: report)
            XCTAssertEqual(calls, 2)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            XCTAssertEqual(try Data(contentsOf: neighbour), Data("voisin".utf8))
            XCTAssertTrue(events.isEmpty)
            // Absence : appel réel, silence.
            LibraryBackupHousekeeping.removeTemporary(target, step: step, remove: counting, report: report)
            XCTAssertEqual(calls, 3)
            XCTAssertTrue(events.isEmpty, "\(step) : déjà absent")
        }
    }

    // MARK: - Site 7 : rotation (aucun filtre d'absence)

    /// Archive reconnue par `isBackup` : bon nom, bonne extension, zip avec une fiche.
    func makeBackup(_ folder: URL, day: Int) throws -> URL {
        let url = folder.appendingPathComponent(LibraryBackup.fileName(at: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400)))
        let archive = try Archive(url: url, accessMode: .create)
        let manifest = Data("{}".utf8)
        try archive.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(manifest.count),
                             provider: { position, size in manifest.subdata(in: Int(position)..<Int(position) + size) })
        XCTAssertTrue(LibraryBackup.isBackup(url))
        return url
    }

    func testSite7NominalRotation() throws {
        let folder = root.appendingPathComponent("choisi")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backups = try (1...4).map { try makeBackup(folder, day: $0) }
        try Data("autre".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 2)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set(backups.suffix(2).map(\.lastPathComponent) + ["notes.txt"]))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 0, "rien à retirer")
        XCTAssertTrue(events.isEmpty)
    }

    func testSite7MissingChosenFolderIsAFallback() throws {
        let folder = root.appendingPathComponent("disparu")
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try LibraryBackup.rotate(in: folder, keep: 2) }))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 0)
        XCTAssertEqual(events.count, 1, "dossier choisi disparu : repli, jamais silence")
        assertFallback(events.first, "sauvegarde_rotation", cause: expected)
    }

    func testSite7UnreadableFolderIsAFallbackWithoutRemoval() throws {
        let folder = root.appendingPathComponent("choisi")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backups = try (1...3).map { try makeBackup(folder, day: $0) }
        lockAll(folder)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try LibraryBackup.rotate(in: folder, keep: 1) }))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 1, report: report), 0)
        unlock(folder)
        XCTAssertTrue(backups.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "aucun retrait")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "sauvegarde_rotation", cause: expected)
    }

    /// Rotation interrompue au milieu : la première ancienne part, l'archive bloquée (immuable) reste, la suivante est
    /// intacte (la boucle s'arrête), les récentes et les fichiers étrangers ne bougent pas ; retour 0 et un événement.
    func testSite7PartialRotationKeepsWhatWasAlreadyRemovedAndReturnsZero() throws {
        let folder = root.appendingPathComponent("choisi")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backups = try (1...5).map { try makeBackup(folder, day: $0) }
        try Data("autre".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        // keep 2 : anciennes, de la plus récente à la plus vieille = jour 3, jour 2, jour 1.
        let (first, blocked, untouched) = (backups[2], backups[1], backups[0])
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: blocked.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: blocked.path) }
        // Qualification du montage : l'archive immuable refuse le retrait, la liste reste lisible.
        XCTAssertEqual((try? FileManager.default.attributesOfItem(atPath: blocked.path)[.immutable] as? Bool) ?? false, true)
        XCTAssertNoThrow(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        var expectedError: Error?
        do { try FileManager.default.removeItem(at: blocked) } catch { expectedError = error }
        let expected = DiagnosticCause.from(try XCTUnwrap(expectedError, "l'immuabilité bloque bien le retrait"))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 0, "compte d'origine : 0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "la première ancienne est partie")
        XCTAssertTrue(FileManager.default.fileExists(atPath: blocked.path), "l'archive bloquée reste")
        XCTAssertTrue(FileManager.default.fileExists(atPath: untouched.path), "la suivante est intacte")
        XCTAssertTrue(backups.suffix(2).allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "récentes intactes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("notes.txt").path))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "sauvegarde_rotation", cause: expected)
    }

    // MARK: - Confidentialité (C7')

    /// L'événement réellement capturé ne transporte ni nom de sauvegarde, ni dossier, ni chemin.
    func testCapturedEventLineCarriesNoName() throws {
        let sentinel = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
            NSLocalizedDescriptionKey: "Kyokasho-sentinelle.kyokasho-sauvegarde",
            NSFilePathErrorKey: "/private/dossier-sentinelle/Kyokasho-sentinelle.kyokasho-sauvegarde",
        ])
        LibraryBackupHousekeeping.removeTemporary(root.appendingPathComponent("x"), step: "sauvegarde_temporaire_non_efface",
                                                  remove: { _ in throw sentinel }, report: report)
        let line = DiagnosticLine.event(try XCTUnwrap(events.first), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("[erreur] [sauvegarde]"), line)
        XCTAssertTrue(line.contains("étape=sauvegarde_temporaire_non_efface issue=repli cause=\(NSCocoaErrorDomain)#\(NSFileWriteNoPermissionError)"), line)
        for leak in ["sentinelle", "dossier", "/private", "doc="] { XCTAssertFalse(line.contains(leak), line) }
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@_spi(Testing) import DiagnosticKit
import GRDB
@testable import ReaderCore
import XCTest

/// PLAN-DIAG-001 E3 tranche 2 (inventaire `E3-T2-INVENTAIRE-BACKUP-v2.md`, AV-DIAG-004) : chaque opération annexe de la
/// sauvegarde garde son repli, émet un événement complet sur une vraie erreur et se tait sur une absence normale.
/// Tout se fait dans un dossier temporaire (aucune bibliothèque réelle). Chaque retrait de droits est rétabli à la fin
/// du test, même s'il échoue (`addTeardownBlock`, retour de `chmod` vérifié).
final class LibraryBackupHousekeepingTests: XCTestCase {
    var root: URL!
    var events: [DiagnosticEvent] = []
    var report: LibraryBackupHousekeeping.Report { { [unowned self] in self.events.append($0) } }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-housekeeping-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        events = []
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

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

    /// Retire des droits (retour vérifié) et garantit leur rétablissement vérifié à la fin du test, quoi qu'il arrive.
    func restrict(_ url: URL, _ mode: mode_t, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, mode), 0, "droits retirés", file: file, line: line)
        addTeardownBlock {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            XCTAssertEqual(chmod(url.path, 0o755), 0, "droits rétablis", file: file, line: line)
        }
    }
    func restore(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, 0o755), 0, "droits rétablis", file: file, line: line)
    }

    /// Enregistreur dont chaque émission vérifie, **au moment de `report`**, que sa clé vient d'être admise par `filter`.
    func checkingReport(_ filter: DiagnosticOnceFilter) -> LibraryBackupHousekeeping.Report {
        { [unowned self] event in
            XCTAssertFalse(filter.admit(event.step, event.cause), "clé admise avant report")
            self.events.append(event)
        }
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
        restrict(locked, 0)
        XCTAssertEqual(observe { try fm.contentsOfDirectory(atPath: locked.path) }, "\(NSCocoaErrorDomain) 257 panne")
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: locked, includingPropertiesForKeys: nil) }, "\(NSCocoaErrorDomain) 257 panne")
        XCTAssertEqual(observe { try fm.removeItem(at: inside) }, "\(NSCocoaErrorDomain) 513 panne")
        restore(locked)
    }

    // MARK: - Sites 1 et 2 : signet (plafonnés)

    func testSite1CorruptBookmarksSameCauseAreCappedAcrossDistinctInputs() throws {
        let filter = DiagnosticOnceFilter()
        let fixtures = [Data("pas un signet".utf8), Data([0, 1, 2, 3, 4, 5, 6, 7])]
        func realCause(_ data: Data) throws -> DiagnosticCause {
            DiagnosticCause.from(try XCTUnwrap(thrown { var stale = false; return try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) }))
        }
        let causes = try fixtures.map(realCause)
        XCTAssertEqual(causes[0], causes[1], "deux signets corrompus distincts, même cause réelle")
        var resolveCalls = 0, made = 0, stored = 0
        let resolve: (Data, inout Bool) throws -> URL = { data, stale in
            resolveCalls += 1
            return try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) // vrai appel Foundation
        }
        for data in fixtures {
            XCTAssertNil(LibraryBackupHousekeeping.resolveFolder(bookmark: data, resolve: resolve,
                                                                 makeBookmark: { _ in made += 1; return Data() },
                                                                 store: { _ in stored += 1 }, filter: filter, report: checkingReport(filter)))
        }
        XCTAssertEqual(resolveCalls, 2)
        XCTAssertEqual(made, 0, "pas de renouvellement")
        XCTAssertEqual(stored, 0, "pas d'écriture")
        XCTAssertEqual(events.count, 1, "même cause, entrées distinctes : une émission par lancement")
        assertFallback(events.first, "sauvegarde_signet_illisible", cause: causes[0])
        filter.reset()
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: fixtures[1], resolve: resolve, store: { _ in }, filter: filter,
                                                    report: checkingReport(filter))
        XCTAssertEqual(resolveCalls, 3)
        XCTAssertEqual(events.count, 2, "lancement neuf : réémission")
    }

    func testSite1ValidBookmarkIsSilentWithAFreshFilterAndAfterRepair() throws {
        let folder = root.appendingPathComponent("dossier")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let valid = try folder.bookmarkData()
        func same(_ a: URL?, _ b: URL) -> Bool { a?.standardizedFileURL.resolvingSymlinksInPath() == b.standardizedFileURL.resolvingSymlinksInPath() }
        var stored = 0
        // Filtre vierge : un signet valide ne produit rien.
        let fresh = DiagnosticOnceFilter()
        XCTAssertTrue(same(LibraryBackupHousekeeping.resolveFolder(bookmark: valid, store: { _ in stored += 1 }, filter: fresh,
                                                                   report: checkingReport(fresh)), folder))
        XCTAssertEqual(stored, 0, "non périmé : rien d'écrit")
        XCTAssertTrue(events.isEmpty)
        // Réparation sans remise à zéro, avec le filtre de la panne.
        let filter = DiagnosticOnceFilter()
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data("pas un signet".utf8), store: { _ in }, filter: filter,
                                                    report: checkingReport(filter))
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(same(LibraryBackupHousekeeping.resolveFolder(bookmark: valid, store: { _ in stored += 1 }, filter: filter,
                                                                   report: checkingReport(filter)), folder))
        XCTAssertEqual(events.count, 1, "réparé : aucune nouvelle émission")
    }

    func testSite2StaleRefreshFailureKeepsTheURLAndTheStoredBookmark() {
        let filter = DiagnosticOnceFilter()
        let url = root.appendingPathComponent("dossier")
        var storedBytes = Data([7, 7]) // signet rangé avant la séquence
        var storeCalls = 0
        var received: [URL] = []
        var code = NSFileReadUnknownError
        let stale: (Data, inout Bool) throws -> URL = { _, isStale in isStale = true; return url }
        let failing: (URL) throws -> Data = { target in received.append(target); throw self.cocoa(code) }
        let store: (Data) -> Void = { storeCalls += 1; storedBytes = $0 }
        for input in [Data([1]), Data([2])] {
            XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: input, resolve: stale, makeBookmark: failing,
                                                                   store: store, filter: filter, report: checkingReport(filter)), url)
        }
        code = NSFileReadNoPermissionError
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([3]), resolve: stale, makeBookmark: failing, store: store,
                                                    filter: filter, report: checkingReport(filter))
        XCTAssertEqual(received, [url, url, url], "le renouvellement vise l'URL résolue")
        XCTAssertEqual(storeCalls, 0)
        XCTAssertEqual(storedBytes, Data([7, 7]), "ancien signet gardé sur toute la séquence")
        XCTAssertEqual(events.count, 2, "même cause (entrées distinctes) : une ; cause distincte : une autre")
        assertFallback(events.first, "sauvegarde_signet_non_rafraichi", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: NSFileReadUnknownError))
        assertFallback(events.last, "sauvegarde_signet_non_rafraichi", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: NSFileReadNoPermissionError))
        filter.reset()
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([4]), resolve: stale, makeBookmark: failing, store: store,
                                                    filter: filter, report: checkingReport(filter))
        XCTAssertEqual(events.count, 3, "lancement neuf : réémission")
        // Réparation sans remise à zéro : renouvelé, rangé une fois, silence.
        let fresh = Data([9, 9])
        var made = 0
        XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: Data([5]), resolve: stale,
                                                               makeBookmark: { made += 1; XCTAssertEqual($0, url); return fresh },
                                                               store: store, filter: filter, report: checkingReport(filter)), url)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(storeCalls, 1)
        XCTAssertEqual(storedBytes, fresh)
        XCTAssertEqual(events.count, 3)
    }

    func testSite2StaleRenewalWithAFreshFilterIsSilent() {
        let filter = DiagnosticOnceFilter()
        let url = root.appendingPathComponent("dossier")
        var made = 0, storeCalls = 0
        XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, stale in stale = true; return url },
                                                               makeBookmark: { made += 1; XCTAssertEqual($0, url); return Data([9]) },
                                                               store: { XCTAssertEqual($0, Data([9])); storeCalls += 1 },
                                                               filter: filter, report: checkingReport(filter)), url)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(storeCalls, 1)
        XCTAssertTrue(events.isEmpty)
    }

    func testSite2NotStaleNeverRefreshes() {
        let filter = DiagnosticOnceFilter()
        var made = 0, stored = 0
        let url = root.appendingPathComponent("dossier")
        XCTAssertEqual(LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, _ in url },
                                                               makeBookmark: { _ in made += 1; return Data() },
                                                               store: { _ in stored += 1 }, filter: filter, report: checkingReport(filter)), url)
        XCTAssertEqual(made, 0)
        XCTAssertEqual(stored, 0)
        XCTAssertTrue(events.isEmpty)
    }

    /// Les deux étapes plafonnées ne se suppriment pas entre elles pour une même cause (même filtre local).
    func testSignetStepsAreIndependentForTheSameCause() {
        let filter = DiagnosticOnceFilter()
        let error = cocoa(NSFileReadUnknownError)
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, _ in throw error }, store: { _ in },
                                                    filter: filter, report: checkingReport(filter))
        _ = LibraryBackupHousekeeping.resolveFolder(bookmark: Data([1]), resolve: { _, stale in stale = true; return self.root },
                                                    makeBookmark: { _ in throw error }, store: { _ in }, filter: filter,
                                                    report: checkingReport(filter))
        XCTAssertEqual(events.map { $0.step.description }, ["sauvegarde_signet_illisible", "sauvegarde_signet_non_rafraichi"])
    }

    // MARK: - Site 3 : comptage

    func testSite3CountsExactlyAndFallsBackToZeroOnARealError() throws {
        let executed = Executed()
        var configuration = Configuration()
        configuration.prepareDatabase { db in db.trace { executed.add($0.description) } }
        let queue = try DatabaseQueue(path: root.appendingPathComponent("b.sqlite").path, configuration: configuration)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE note (id INTEGER PRIMARY KEY)")
            try db.execute(sql: "CREATE TABLE vide (id INTEGER PRIMARY KEY)")
            try db.execute(sql: "INSERT INTO note DEFAULT VALUES; INSERT INTO note DEFAULT VALUES; INSERT INTO note DEFAULT VALUES")
        }
        XCTAssertEqual(LibraryBackupHousekeeping.count(queue, table: "note", report: report), 3, "passage prouvé : compte exact")
        executed.clear()
        XCTAssertEqual(LibraryBackupHousekeeping.count(queue, table: "vide", report: report), 0)
        XCTAssertTrue(executed.contains("SELECT COUNT(*) FROM vide"), "table vide : la vraie requête a bien été exécutée")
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
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, list: counting, report: report), [], "vide, pas absent")
        XCTAssertEqual(calls, 2)
        for name in ["zeta", "Ovis", ".DS_Store", "alpha"] {
            try FileManager.default.createDirectory(at: models.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, list: counting, report: report), ["Ovis", "alpha", "zeta"])
        XCTAssertEqual(calls, 3)
        XCTAssertTrue(events.isEmpty)
        restrict(models, 0)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.contentsOfDirectory(atPath: models.path) }))
        XCTAssertEqual(expected, .systeme(domain: .test(NSCocoaErrorDomain), code: NSFileReadNoPermissionError), "refus réel constaté")
        XCTAssertEqual(LibraryBackupHousekeeping.modelNames(in: models, list: counting, report: report), [])
        XCTAssertEqual(calls, 4)
        restore(models)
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
            // Cause attendue relevée sur un jumeau verrouillé, pour ne pas toucher au témoin.
            let twin = parent.appendingPathComponent("jumeau")
            try FileManager.default.createDirectory(at: twin, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: twin.appendingPathComponent("octets.bin"))
            restrict(twin, 0o500)
            let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.removeItem(at: twin) }))
            restore(twin)
            try FileManager.default.removeItem(at: twin)
            // Panne réelle : le dossier cible n'accepte plus d'écriture, son contenu ne peut pas partir.
            restrict(target, 0o500)
            LibraryBackupHousekeeping.removeTemporary(target, step: step, remove: counting, report: report)
            restore(target)
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("octets.bin")), Data("témoin".utf8), "\(step) : dossier gardé")
            XCTAssertEqual(try Data(contentsOf: neighbour), Data("voisin".utf8), "\(step) : voisin intact après la panne")
            XCTAssertEqual(events.count, 1, "\(step)")
            assertFallback(events.first, step.description, cause: expected)
            // Succès : retiré, voisin intact, silence.
            events = []
            LibraryBackupHousekeeping.removeTemporary(target, step: step, remove: counting, report: report)
            XCTAssertEqual(calls, 2)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            XCTAssertEqual(try Data(contentsOf: neighbour), Data("voisin".utf8))
            XCTAssertTrue(events.isEmpty)
            // Absence : appel réel, silence, voisin intact.
            LibraryBackupHousekeeping.removeTemporary(target, step: step, remove: counting, report: report)
            XCTAssertEqual(calls, 3)
            XCTAssertEqual(try Data(contentsOf: neighbour), Data("voisin".utf8))
            XCTAssertTrue(events.isEmpty, "\(step) : déjà absent")
        }
    }

    // MARK: - Site 7 : rotation (aucun filtre d'absence)

    /// Vraie sauvegarde synthétique (`LibraryBackup.write`, même montage que `LibraryBackupTests`), datée `day`.
    func makeBackup(_ folder: URL, day: Int) throws -> URL {
        let live = root.appendingPathComponent("live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: live.appendingPathComponent("kyokasho.sqlite").path)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE note (id INTEGER PRIMARY KEY, body TEXT)")
            try db.execute(sql: "INSERT INTO note (body) VALUES (?)", arguments: ["jour \(day)"])
        }
        try Data("pdf \(day)".utf8).write(to: live.appendingPathComponent("a.pdf"))
        let source = LibraryBackup.Source(databases: [("kyokasho/kyokasho.sqlite", queue)], folders: [],
                                          files: [("documents/a.pdf", live.appendingPathComponent("a.pdf"))],
                                          counts: ["documents": 1], models: [])
        let url = folder.appendingPathComponent(LibraryBackup.fileName(at: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400)))
        try LibraryBackup.write(source, to: url, appVersion: "test")
        XCTAssertTrue(LibraryBackup.isBackup(url))
        return url
    }

    func snapshot(_ folder: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            out[name] = try Data(contentsOf: folder.appendingPathComponent(name))
        }
        return out
    }

    func testSite7NominalRotation() throws {
        let folder = root.appendingPathComponent("choisi")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backups = try (1...4).map { try makeBackup(folder, day: $0) }
        try Data("autre".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let kept = try snapshot(folder).filter { !backups.prefix(2).map(\.lastPathComponent).contains($0.key) }
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 2)
        XCTAssertEqual(try snapshot(folder), kept, "les deux plus anciennes parties, le reste intact octet pour octet")
        // Plus rien à retirer : même voie (l'assistant n'a pas d'autre branche, garde de câblage), inventaire inchangé.
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 0)
        XCTAssertEqual(try snapshot(folder), kept)
        XCTAssertTrue(events.isEmpty)
    }

    func testSite7ChosenFolderThatDisappearedIsAFallback() throws {
        let folder = root.appendingPathComponent("choisi")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try makeBackup(folder, day: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "le dossier existait")
        try FileManager.default.removeItem(at: folder)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try LibraryBackup.rotate(in: folder, keep: 2) }))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 0)
        XCTAssertEqual(events.count, 1, "dossier choisi disparu : repli, jamais silence")
        assertFallback(events.first, "sauvegarde_rotation", cause: expected)
    }

    func testSite7UnreadableFolderIsAFallbackWithoutRemoval() throws {
        let folder = root.appendingPathComponent("choisi")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try (1...3).map { try makeBackup(folder, day: $0) }
        let before = try snapshot(folder)
        restrict(folder, 0)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try LibraryBackup.rotate(in: folder, keep: 1) }))
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 1, report: report), 0)
        restore(folder)
        XCTAssertEqual(try snapshot(folder), before, "aucun retrait")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "sauvegarde_rotation", cause: expected)
    }

    /// Rotation interrompue au milieu : la première ancienne part, l'archive bloquée (immuable) reste, la suivante est
    /// intacte (la boucle s'arrête), les récentes et le fichier étranger ne bougent pas ; retour 0 et un événement.
    func testSite7PartialRotationKeepsWhatWasAlreadyRemovedAndReturnsZero() throws {
        let fm = FileManager.default
        // Qualification sur un montage jumeau : un premier retrait réussit, puis l'archive immuable refuse, et la liste
        // reste lisible.
        let twin = root.appendingPathComponent("jumeau")
        try fm.createDirectory(at: twin, withIntermediateDirectories: true)
        let freeTwin = try makeBackup(twin, day: 1)
        let lockedTwin = try makeBackup(twin, day: 2)
        try fm.setAttributes([.immutable: true], ofItemAtPath: lockedTwin.path)
        addTeardownBlock { XCTAssertNoThrow(try fm.setAttributes([.immutable: false], ofItemAtPath: lockedTwin.path)) }
        XCTAssertNoThrow(try fm.removeItem(at: freeTwin), "premier retrait réussi")
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try fm.removeItem(at: lockedTwin) }, "l'immuabilité bloque le retrait"))
        XCTAssertNoThrow(try fm.contentsOfDirectory(at: twin, includingPropertiesForKeys: nil), "liste toujours lisible")

        let folder = root.appendingPathComponent("choisi")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let backups = try (1...5).map { try makeBackup(folder, day: $0) }
        try Data("autre".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        // Ordre relevé sur les noms avant l'appel : tri décroissant, `keep` 2 ⇒ anciennes = 3e, 4e, 5e noms.
        let order = backups.map(\.lastPathComponent).sorted(by: >)
        let old = Array(order.dropFirst(2))
        XCTAssertEqual(old.count, 3)
        let (first, blocked, next) = (old[0], old[1], old[2])
        let blockedURL = folder.appendingPathComponent(blocked)
        try fm.setAttributes([.immutable: true], ofItemAtPath: blockedURL.path)
        addTeardownBlock { XCTAssertNoThrow(try fm.setAttributes([.immutable: false], ofItemAtPath: blockedURL.path)) }
        let before = try snapshot(folder)
        XCTAssertEqual(LibraryBackupHousekeeping.rotate(in: folder, keep: 2, report: report), 0, "compte d'origine : 0")
        var expectedAfter = before
        expectedAfter[first] = nil
        XCTAssertEqual(try snapshot(folder), expectedAfter,
                       "première ancienne partie ; bloquée, suivante (\(next)), récentes et fichier étranger intacts octet pour octet")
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

/// Requêtes SQL exécutées (trace GRDB, appelée depuis la file de la base).
final class Executed: @unchecked Sendable {
    private let lock = NSLock()
    private var sql: [String] = []
    func add(_ s: String) { lock.withLock { sql.append(s) } }
    func clear() { lock.withLock { sql.removeAll() } }
    func contains(_ s: String) -> Bool { lock.withLock { sql.contains(s) } }
}

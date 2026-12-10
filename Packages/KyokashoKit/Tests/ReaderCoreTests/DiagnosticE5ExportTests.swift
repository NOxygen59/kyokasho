// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Darwin
@testable import DiagnosticKit
import ReaderCore
import XCTest

struct E5ExportFixture {
    let root: URL
    let store: DiagnosticStore
    static let state = DiagnosticExportState(version: "9.1.0", build: "12", documents: 0, notes: 2, cards: nil,
                                             freeBytes: 4096, models: .init(official: [], importedIDs: []))
    static let stamp = "2026-01-02T12:00:00Z"

    init(ready: Bool = true) throws {
        // Fondation peut ignorer TMPDIR sur Mac ; laisser l'appelant confiner les fixtures à sa copie de travail.
        let temporary = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        root = temporary.appendingPathComponent("e5-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = DiagnosticStore(folder: root.appendingPathComponent("Diagnostics", isDirectory: true))
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        if ready { _ = store.diskQueue.sync { store.migrate(storedRevision: DiagnosticFileMigration.revision) { _ in } } }
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
    func put(_ text: String, at url: URL) throws { try Data(text.utf8).write(to: url) }
    func capture() throws -> DiagnosticExportCapture {
        try XCTUnwrap(store.diskQueue.sync { store.captureExport(energyByteLimit: DiagnosticFiles.energyRotationBytes) })
    }
    func payload(_ state: DiagnosticExportState = Self.state) throws -> DiagnosticExportPayload {
        try DiagnosticExportReport.render(capture(), state: state)
    }
    static func row(_ step: StaticString, op: UInt32 = 12, parent: UInt32? = nil, level: DiagnosticLevel = .info,
                    zone: DiagnosticZone = .importation, outcome: DiagnosticOutcome = .succes, counts: [DiagnosticCount] = []) -> String {
        DiagnosticLine.event(.init(level, zone, step, outcome: outcome, cause: level == .erreur ? .permission : .aucune,
                                   op: .init(raw: op), parent: parent.map(DiagnosticOperation.init(raw:)), durationMs: 34,
                                   memoryMB: 67, counts: counts), at: Date(timeIntervalSince1970: 1_767_355_200),
                             timeZone: TimeZone(secondsFromGMT: 9 * 3600)!) + "\n"
    }
}

final class DiagnosticE5ExportTests: XCTestCase {
    private let fm = FileManager.default

    func testVersionedSingleFileWithMissingUnreadableAndOversizeSections() async throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let store = f.store
        let invalid = Data([0xFF, 10])
        try f.put("", at: store.journal)
        XCTAssertEqual(mkfifo(store.energy.path, 0o600), 0)
        let files = DiagnosticExportFiles(temporaryDirectory: f.root)
        let lease = try await files.prepare(f.payload())
        let bytes = try Data(contentsOf: lease.url)
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertEqual(lease.url.lastPathComponent, "diagnostic.txt")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: lease.url.deletingLastPathComponent().path), ["diagnostic.txt"])
        XCTAssertTrue(text.hasPrefix("KYOKASHO-DIAGNOSTIC 1\n[etat]\n"))
        XCTAssertEqual(text.split(separator: "\n").filter { $0.hasPrefix("[") },
                       ["[etat]", "[journal_actuel]", "[journal_precedent]", "[batterie]"])
        XCTAssertTrue(text.contains("[journal_actuel]\nstatut=vide"))
        XCTAssertTrue(text.contains("[journal_precedent]\nstatut=absent"))
        XCTAssertTrue(text.contains("[batterie]\nstatut=illisible"))
        let finished = await files.finish(lease)
        XCTAssertTrue(finished)

        try fm.createDirectory(at: store.previousJournal, withIntermediateDirectories: false)
        try fm.removeItem(at: store.energy)
        try fm.createSymbolicLink(at: store.energy, withDestinationURL: store.journal)
        // Une seule ligne dépasse le suffixe autorisé, y compris si elle se termine par LF.
        try f.put(String(repeating: "X", count: DiagnosticJournalPolicy.rotationBytes) + "\n", at: store.journal)
        let capture = try f.capture()
        XCTAssertEqual(capture.current.bytes.count, DiagnosticJournalPolicy.rotationBytes)
        XCTAssertGreaterThan(capture.current.offset, 0)
        XCTAssertEqual(capture.previous.status, .unreadable)
        XCTAssertEqual(capture.battery.status, .unreadable)
        let oversized = try DiagnosticExportReport.render(capture, state: E5ExportFixture.state).bytes
        let cut = try XCTUnwrap(String(data: oversized, encoding: .utf8))
        XCTAssertTrue(cut.contains("[journal_actuel]\nstatut=tronque\nentree_tronquee=1"))
        XCTAssertFalse(cut.contains("XXXXX"))

        let neighbor = f.root.appendingPathComponent("voisin.txt")
        try f.put(E5ExportFixture.row("lancement"), at: neighbor)
        try fm.removeItem(at: store.energy)
        try fm.linkItem(at: neighbor, to: store.energy)
        let linked = try f.capture().battery
        XCTAssertEqual(linked.status, .unreadable)
        XCTAssertTrue(linked.bytes.isEmpty)

        try invalid.write(to: store.journal)
        XCTAssertTrue(String(decoding: try f.payload().bytes, as: UTF8.self).contains("statut=illisible\nentree_tronquee=0\nsortie_tronquee=0\nlignes_omises=1"))
        let row = E5ExportFixture.row("import")
        try f.put(String(repeating: row, count: 16) + "fragment final", at: store.journal)
        let limited = try DiagnosticExport.render(f.capture(), state: E5ExportFixture.state, journalBudget: 750,
                                                  energyBudget: 300, batteryHeader: "colonnes") { _ in .omitted }.bytes
        let rendered = String(decoding: limited, as: UTF8.self)
        XCTAssertLessThanOrEqual(limited.count, 1800)
        XCTAssertTrue(rendered.contains("[journal_actuel]\nstatut=tronque\nentree_tronquee=1\nsortie_tronquee=1"))
        XCTAssertTrue(rendered.contains("étape=import issue=succes t=34ms mem=67Mo\n"))
        XCTAssertFalse(rendered.contains("fragment final"))
        XCTAssertTrue(rendered.contains("[batterie]\nstatut=illisible"))
        XCTAssertThrowsError(try DiagnosticExport.render(f.capture(), state: E5ExportFixture.state, journalBudget: 10,
                                                         energyBudget: 300, batteryHeader: "") { _ in .omitted })
    }

    func testBlockedMigrationReadsNothingAndSharesNothing() throws {
        let f = try E5ExportFixture(ready: false); defer { f.clean() }
        let store = f.store
        let synthetic = E5ExportFixture.row("import")
        try f.put(synthetic, at: store.journal)
        XCTAssertEqual(mkfifo(store.energy.path, 0o600), 0)
        var ops = store.fileSystemOperations(); ops.move = { _, _ in false }
        XCTAssertEqual(store.diskQueue.sync { store.migrate(storedRevision: 0, operations: ops) { _ in XCTFail() } }, .blocked)
        XCTAssertNil(store.diskQueue.sync { store.captureExport(energyByteLimit: 512) })
        XCTAssertEqual(try String(contentsOf: store.journal, encoding: .utf8), synthetic)
        XCTAssertFalse(fm.fileExists(atPath: f.root.appendingPathComponent("KyokashoDiagnosticExport").path))
        // Un nouveau store prêt refuse aussi un dossier Diagnostics remplacé par un lien.
        let ready = DiagnosticStore(folder: f.root.appendingPathComponent("lien", isDirectory: true))
        try fm.createSymbolicLink(at: ready.folder, withDestinationURL: store.folder)
        let capture = try XCTUnwrap(ready.diskQueue.sync {
            _ = ready.migrate(storedRevision: DiagnosticFileMigration.revision) { _ in }
            return ready.captureExport(energyByteLimit: 512)
        })
        XCTAssertEqual(capture.current.status, .unreadable)
        XCTAssertTrue(capture.current.bytes.isEmpty && capture.previous.bytes.isEmpty && capture.battery.bytes.isEmpty)
    }

    func testSentinelsNeverReachTheSharedBytes() async throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let store = f.store
        let stamp = E5ExportFixture.stamp
        let current = """
        \(stamp) [erreur] [pages] op=0000000a parent=0000000b étape=pages_ajout_preparation issue=erreur cause=Kyokasho.SENTINELLE_DOMAINE#7 t=13ms mem=20Mo doc=SENTINELLE_DOC pages=3 autre=SENTINELLE_CHAMP
        \(stamp) [info] [app] Titre SENTINELLE_TITRE /chemin/SENTINELLE_CHEMIN pages=92
        \(stamp) [erreur] [SENTINELLE_ZONE] cause=SENTINELLE_CAUSE
        \(stamp) [alerte] [journal] Lignes perdues : 2 (file pleine), 1 (émises par le journal)
        \(stamp) [erreur] [app] étape=export_SENTINELLE_ETAPE issue=erreur
        \(stamp) [info] [app] op=SENTINELLE_OP parent=SENTINELLE_PARENT étape=lancement issue=succes t=SENTINELLE_DUREE mem=SENTINELLE_MEM
        \(stamp) [erreur] [app] étape=lancement issue=SENTINELLE_ISSUE
        \(stamp) [info] [app] étape=lancement issue=succes texte libre pages=93
        \(stamp) [info] [app] étape=lancement issue=succes pages=10 pages=11
        """
        try f.put(current + "\n", at: store.journal)
        try f.put("\(stamp) [alerte] [journal] Rotation du journal : l'ancien (30 octets) est dans journal.1.txt\n"
                  + "\(stamp) [erreur] [app] SENTINELLE_PRECEDENT\n", at: store.previousJournal)
        try f.put("\(stamp),0.500,0,1,0,0.50,12.25,96,IA : OvisOCR2,9.0,actif,fair,dark,Qwen3.5,SENTINELLE_TACHE,SENTINELLE_DOCUMENT,SENTINELLE_VERSION\n"
                  + "\(stamp),0.500,0,1,0,0.50,12.25,96,SENTINELLE_ACTIVITE\n"
                  + "\(stamp),0.500,0,1,0,0.50,12.25,96,Lecture,NaN,SENTINELLE_ECRAN,fair,SENTINELLE_TEINTE,,,,\n"
                  + "\(stamp),0.500,0,1,0,0.50,Inf,96,Lecture\n", at: store.energy)
        try f.put("SENTINELLE_ISOLEE\n", at: store.folder.appendingPathComponent("journal-avant-diagnostics.txt"))
        try f.put("SENTINELLE_ISOLEE_BATTERIE\n", at: store.folder.appendingPathComponent("energie-avant-diagnostics.csv"))
        let state = DiagnosticExportState(version: "SENTINELLE_BUNDLE", build: "12", documents: nil, notes: nil, cards: nil,
                                          freeBytes: nil, models: .init(official: [], importedIDs: ["SENTINELLE_INVENTAIRE"]))
        let files = DiagnosticExportFiles(temporaryDirectory: f.root)
        let lease = try await files.prepare(f.payload(state))
        let data = try Data(contentsOf: lease.url)
        for forbidden in ["SENTINELLE", "OvisOCR2", "Qwen3.5", "doc=", "ia_chargees", "version_app", "pages=92", "pages=93", "pages=10", "NaN", "Inf", "journal.1.txt"] {
            XCTAssertNil(data.range(of: Data(forbidden.utf8)), forbidden)
        }
        let text = String(decoding: data, as: UTF8.self)
        for useful in ["version=inconnu\nbuild=12", "cause=autre#7 t=13ms mem=20Mo pages=3", "[sans_zone]",
                       "étape=lignes_perdues file_pleine=2 reentrantes=1", "étape=rotation octets=30", "modeles_importes=1",
                       ",96,ia,9.0,actif,dark", ",96,autre,,,", ",96,lecture,,,"] {
            XCTAssertTrue(text.contains(useful), useful)
        }
        XCTAssertTrue(text.contains("lignes_partielles="))
        _ = await files.finish(lease)
    }

    func testKeepsTypedJourneyCorrelationAndBatteryMeasures() throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let store = f.store
        let root = E5ExportFixture.row("import", op: 10, counts: [.init("fichiers", 1)])
        let child = E5ExportFixture.row("import_fichier", op: 11, parent: 10, level: .erreur, outcome: .erreur)
        try f.put(root, at: store.previousJournal)
        try f.put(child + E5ExportFixture.row("export_egalisation", level: .erreur, zone: .export, outcome: .erreur), at: store.journal)
        let sample = EnergySample(date: Date(timeIntervalSince1970: 1_767_355_200), battery: 0.625, charging: true, thermal: 2,
                                  lowPower: true, brightness: 0.4, cpuSeconds: 13.5, memoryMB: 256, activity: "IA : OvisOCR2 · Analyse du document",
                                  cpuPercent: 125.5, screen: .background, tone: "cream", loadedModels: "OvisOCR2")
        let legacy = "2026-01-02T12:00:00Z,-1,0,0,0,0.80,3.00,119,Lecture"
        try f.put([EnergyLog.header, EnergyLog.line(sample), legacy, ""].joined(separator: "\n"), at: store.energy)
        let text = String(decoding: try f.payload().bytes, as: UTF8.self)
        XCTAssertTrue(text.contains("[info] [import] op=0000000a étape=import issue=succes t=34ms mem=67Mo fichiers=1"))
        XCTAssertTrue(text.contains("[erreur] [import] op=0000000b parent=0000000a étape=import_fichier issue=erreur cause=permission t=34ms mem=67Mo"))
        XCTAssertTrue(text.contains("[erreur] [export] op=0000000c étape=export_egalisation issue=erreur"))
        XCTAssertTrue(text.contains("2026-01-02T12:00:00Z,0.625,1,2,1,0.40,13.50,256,ia_et_analyse,125.5,arriere-plan,cream"))
        XCTAssertTrue(text.contains("\(E5ExportFixture.stamp),,0,0,0,0.80,3.00,119,lecture,,,\n"))
    }

    /// D-2 (revue GLM E5B, C2) : `version_app` est toujours remplie par le relevé et n'est jamais recopiée ; elle ne
    /// rend pas une ligne partielle. Seules `ia_chargees`, `taches_ia` et `document` signalent une vraie omission.
    func testAppVersionAloneDoesNotMarkBatteryLinePartial() throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let date = Date(timeIntervalSince1970: 1_767_355_200)
        let nominal = EnergySample(date: date, battery: 0.5, charging: false, thermal: 0, lowPower: false, brightness: 0.5,
                                   cpuSeconds: 1, memoryMB: 96, activity: "Lecture", appVersion: "1.6.8 (129)")
        let withModel = EnergySample(date: date, battery: 0.5, charging: false, thermal: 0, lowPower: false, brightness: 0.5,
                                     cpuSeconds: 1, memoryMB: 96, activity: "Lecture", loadedModels: "OvisOCR2", appVersion: "1.6.8 (129)")
        try f.put([EnergyLog.header, EnergyLog.line(nominal), EnergyLog.line(withModel), ""].joined(separator: "\n"),
                  at: f.store.energy)
        let text = String(decoding: try f.payload().bytes, as: UTF8.self)
        XCTAssertTrue(text.contains("lignes_partielles=1\n"), text)
        XCTAssertFalse(text.contains("1.6.8 (129)"))
    }

    func testTemporaryLeaseCompletionCancellationAndRestart() async throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let payload = try f.payload()
        let files = DiagnosticExportFiles(temporaryDirectory: f.root)
        let neighbor = f.root.appendingPathComponent("voisin.txt")
        try f.put("VOISIN", at: neighbor)
        let lease = try await files.prepare(payload)
        let content = try Data(contentsOf: lease.url)
        XCTAssertEqual(content, payload.bytes)
        let purgeDuringLease = await files.purgeOrphans()
        XCTAssertTrue(purgeDuringLease)
        do { _ = try await files.prepare(payload); XCTFail("un seul bail") } catch {}
        XCTAssertEqual(try Data(contentsOf: lease.url), content)
        let exportedCopy = f.root.appendingPathComponent("copie-volontaire.txt")
        try fm.copyItem(at: lease.url, to: exportedCopy)
        let complete = await files.finish(lease)
        XCTAssertTrue(complete)
        XCTAssertFalse(fm.fileExists(atPath: lease.url.path))
        XCTAssertEqual(try Data(contentsOf: exportedCopy), content)

        let gate = AsyncStream<Void>.makeStream()
        let cancellation = Task {
            for await _ in gate.stream { break }
            return try await files.prepare(payload)
        }
        cancellation.cancel()
        gate.continuation.finish()
        do { _ = try await cancellation.value; XCTFail("préparation annulée") } catch is CancellationError {}
        XCTAssertFalse(fm.fileExists(atPath: lease.url.path))

        let cancelledPresentation = try await files.prepare(payload)
        let stale = await files.finish(lease)
        XCTAssertFalse(stale, "un rappel retardé ne révoque pas le nouveau bail")
        let cancelled = await files.finish(cancelledPresentation)
        XCTAssertTrue(cancelled)
        XCTAssertFalse(fm.fileExists(atPath: lease.url.path))

        let orphan = try await files.prepare(payload)
        let staging = orphan.url.deletingLastPathComponent().appendingPathComponent(".diagnostic.pending")
        try f.put("STAGING", at: staging)
        let restarted = DiagnosticExportFiles(temporaryDirectory: f.root)
        let cleaned = await restarted.purgeOrphans()
        XCTAssertTrue(cleaned)
        XCTAssertFalse(fm.fileExists(atPath: orphan.url.path))
        XCTAssertFalse(fm.fileExists(atPath: staging.path))
        let obstructed = try await restarted.prepare(payload)
        try fm.moveItem(at: obstructed.url, to: f.root.appendingPathComponent("deplace.txt"))
        try fm.createDirectory(at: obstructed.url, withIntermediateDirectories: false)
        let failedRemoval = await restarted.finish(obstructed)
        XCTAssertFalse(failedRemoval)
        do { _ = try await restarted.prepare(payload); XCTFail("ne pas partager si la purge échoue") } catch {}
        try fm.moveItem(at: obstructed.url, to: f.root.appendingPathComponent("obstacle", isDirectory: true))
        let retried = try await restarted.prepare(payload)
        XCTAssertEqual(try Data(contentsOf: retried.url), content)
        XCTAssertEqual(try String(contentsOf: neighbor, encoding: .utf8), "VOISIN")
        _ = await restarted.finish(retried)

        // La purge ne suit pas un dossier dédié remplacé par un lien, même si sa cible contient le nom attendu.
        let dedicated = retried.url.deletingLastPathComponent()
        let outside = f.root.appendingPathComponent("autre-dossier", isDirectory: true)
        try fm.moveItem(at: dedicated, to: outside)
        let otherFile = outside.appendingPathComponent("diagnostic.txt")
        try f.put("VOISIN", at: otherFile)
        try fm.createSymbolicLink(at: dedicated, withDestinationURL: outside)
        let refusedPurge = await restarted.purgeOrphans()
        XCTAssertFalse(refusedPurge)
        do { _ = try await restarted.prepare(payload); XCTFail("ne pas suivre un dossier lié") } catch {}
        XCTAssertEqual(try String(contentsOf: otherFile, encoding: .utf8), "VOISIN")
    }

    func testEraseFamiliesIsolatedNamesAndPartialFailure() async throws {
        let f = try E5ExportFixture(ready: false); defer { f.clean() }
        let store = f.store
        let files = DiagnosticExportFiles(temporaryDirectory: f.root)
        func entry(_ name: String) -> URL { store.folder.appendingPathComponent(name) }
        // Oracle indépendant de l'implémentation : tous les noms DEC-07, y compris le dernier.
        let journalNames = ["journal.txt", "journal.1.txt", "journal-avant-diagnostics.txt"]
            + (2...20).map { "journal-avant-diagnostics-\($0).txt" }
        let energyNames = ["energie.csv", "energie-avant-diagnostics.csv"]
            + (2...20).map { "energie-avant-diagnostics-\($0).csv" }
        let blocked = entry("journal-avant-diagnostics-2.txt")
        let symbolic = entry("journal-avant-diagnostics-3.txt")
        let physical = entry("journal-avant-diagnostics-4.txt")
        let special = entry("journal-avant-diagnostics-5.txt")
        let refused = Set([blocked, symbolic, physical, special].map(\.lastPathComponent))
        let neighbor = entry("journal-avant-diagnostics-21.txt")
        let marker = f.root.appendingPathComponent("session.json")
        for name in journalNames + energyNames where !refused.contains(name) { try f.put(name, at: entry(name)) }
        try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
        let child = blocked.appendingPathComponent("voisin.txt")
        try f.put("ENFANT", at: child)
        try f.put("VOISIN", at: neighbor)
        try f.put("MARQUEUR", at: marker)
        try fm.createSymbolicLink(at: symbolic, withDestinationURL: neighbor)
        try fm.linkItem(at: neighbor, to: physical)
        XCTAssertEqual(mkfifo(special.path, 0o600), 0)

        let partial = await files.eraseUnshared(.journal, in: store)
        XCTAssertEqual(partial?.familyComplete, false)
        XCTAssertEqual(partial?.privateCopyComplete, true, "un temporaire absent n'est pas un échec")
        XCTAssertFalse(store.isReady, "DEC-07 reste bloqué")
        for name in journalNames {
            XCTAssertEqual(fm.fileExists(atPath: entry(name).path), refused.contains(name), name)
        }
        for name in energyNames { XCTAssertEqual(try String(contentsOf: entry(name), encoding: .utf8), name) }
        XCTAssertEqual(try String(contentsOf: child, encoding: .utf8), "ENFANT")
        XCTAssertEqual(try String(contentsOf: neighbor, encoding: .utf8), "VOISIN")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "MARQUEUR")

        // Dégager les seules entrées adverses du test, puis réessayer sur les mêmes noms et les absences.
        for (index, url) in [blocked, symbolic, physical, special].enumerated() {
            try fm.moveItem(at: url, to: f.root.appendingPathComponent("obstacle-\(index)"))
        }
        let retried = await files.eraseUnshared(.journal, in: store)
        XCTAssertEqual(retried?.familyComplete, true)
        let energy = await files.eraseUnshared(.energy, in: store)
        XCTAssertEqual(energy?.familyComplete, true)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: store.folder.path)), [neighbor.lastPathComponent])
        XCTAssertEqual(try String(contentsOf: neighbor, encoding: .utf8), "VOISIN")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "MARQUEUR")
        XCTAssertFalse(store.isReady)

        // Le nom Diagnostics lui-même ne doit pas rediriger l'effacement vers le dossier déplacé.
        try f.put("À CONSERVER", at: store.journal)
        let other = f.root.appendingPathComponent("dossier-voisin", isDirectory: true)
        try fm.moveItem(at: store.folder, to: other)
        let absent = await files.eraseUnshared(.journal, in: store)
        XCTAssertEqual(absent?.familyComplete, true)
        try fm.createSymbolicLink(at: store.folder, withDestinationURL: other)
        let linked = await files.eraseUnshared(.journal, in: store)
        XCTAssertEqual(linked?.familyComplete, false)
        XCTAssertEqual(try String(contentsOf: other.appendingPathComponent("journal.txt"), encoding: .utf8), "À CONSERVER")
    }

    func testEraseInvalidatesOldPendingSampleAndPreparedExport() async throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let store = f.store
        let files = DiagnosticExportFiles(temporaryDirectory: f.root)
        let journal = E5ExportFixture.row("lancement", zone: .app)
        let admitted = "2026-01-02T11:59:58Z,0.900,0,0,0,0.40,12.00,256,Lecture"
        let pending = "2026-01-02T11:59:59Z,0.800,0,0,0,0.40,13.00,256,Lecture"
        let fresh = "2026-01-02T12:00:00Z,0.700,0,0,0,0.40,14.00,256,Lecture"
        try f.put(journal, at: store.journal)
        let release = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let pendingJob = Task {
            let generation = store.energyRevision
            started.continuation.yield(())
            started.continuation.finish()
            for await _ in release.stream { break }
            return await store.readOnDisk {
                store.appendEnergy(pending, generation: generation, header: EnergyLog.header, limit: DiagnosticFiles.energyRotationBytes) {
                    EnergyLog.rotated($0, keeping: $1)
                }
            }
        }
        defer { release.continuation.finish(); pendingJob.cancel() }
        for await _ in started.stream { break }

        let before = await store.readOnDisk {
            store.appendEnergy(admitted, generation: store.energyRevision, header: EnergyLog.header, limit: DiagnosticFiles.energyRotationBytes) {
                EnergyLog.rotated($0, keeping: $1)
            }
        }
        XCTAssertTrue(before)
        let inFlight = try f.capture()
        XCTAssertEqual(inFlight.battery.bytes, Data((EnergyLog.header + "\n" + admitted + "\n").utf8))
        let prepared = try await files.prepare(f.payload())
        XCTAssertTrue(prepared.isCurrent)
        let original = try Data(contentsOf: prepared.url)
        let savedCopy = f.root.appendingPathComponent("copie-volontaire.txt")
        try fm.copyItem(at: prepared.url, to: savedCopy)
        let staging = prepared.url.deletingLastPathComponent().appendingPathComponent(".diagnostic.pending")
        let neighbor = staging.deletingLastPathComponent().appendingPathComponent("voisin.txt")
        try f.put("TEMPORAIRE", at: staging)
        try f.put("VOISIN", at: neighbor)

        let erased = await files.eraseUnshared(.energy, in: store)
        XCTAssertEqual(erased?.familyComplete, true)
        XCTAssertEqual(erased?.privateCopyComplete, true)
        XCTAssertFalse(prepared.isCurrent)
        XCTAssertFalse(fm.fileExists(atPath: prepared.url.path))
        XCTAssertFalse(fm.fileExists(atPath: staging.path))
        XCTAssertEqual(try Data(contentsOf: savedCopy), original)
        XCTAssertEqual(try String(contentsOf: neighbor, encoding: .utf8), "VOISIN")
        release.continuation.yield(())
        let staleAppend = await pendingJob.value
        XCTAssertFalse(staleAppend)
        XCTAssertFalse(fm.fileExists(atPath: store.energy.path), "la mesure en vol ne recrée pas le relevé")
        let stalePayload = try DiagnosticExportReport.render(inFlight, state: E5ExportFixture.state)
        do { _ = try await files.prepare(stalePayload); XCTFail("la capture d'avant la coupure ne peut plus être préparée") } catch {}
        XCTAssertFalse(fm.fileExists(atPath: prepared.url.path))

        let after = await store.readOnDisk {
            store.appendEnergy(fresh, generation: store.energyRevision, header: EnergyLog.header, limit: DiagnosticFiles.energyRotationBytes) {
                EnergyLog.rotated($0, keeping: $1)
            }
        }
        XCTAssertTrue(after)
        let payload = try f.payload()
        let newLease = try await files.prepare(payload)
        let text = try String(contentsOf: newLease.url, encoding: .utf8)
        XCTAssertTrue(text.contains("étape=lancement") && text.contains(",0.700,"))
        XCTAssertFalse(text.contains(",0.900,") || text.contains(",0.800,"))
        let oldRelease = await files.finish(prepared)
        XCTAssertFalse(oldRelease, "l'annulation tardive ne retire pas le nouveau bail")
        let generation = store.energyRevision
        let journalErased = await files.eraseUnshared(.journal, in: store)
        XCTAssertEqual(journalErased?.familyComplete, true)
        XCTAssertFalse(newLease.isCurrent, "les deux familles révoquent l'export commun")
        XCTAssertEqual(store.energyRevision, generation, "effacer le journal n'invalide pas un relevé Batterie")
        XCTAssertEqual(try String(contentsOf: store.energy, encoding: .utf8), EnergyLog.header + "\n" + fresh + "\n")
    }

    func testEraseReportsAndRetriesPrivateCopyFailure() async throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let files = DiagnosticExportFiles(temporaryDirectory: f.root)
        try f.put("À retirer", at: f.store.journal)
        let lease = try await files.prepare(f.payload())
        let savedCopy = f.root.appendingPathComponent("copie-volontaire.txt")
        let data = try Data(contentsOf: lease.url)
        try fm.moveItem(at: lease.url, to: savedCopy)
        try fm.createDirectory(at: lease.url, withIntermediateDirectories: false)
        let first = await files.eraseUnshared(.journal, in: f.store)
        XCTAssertEqual(first?.familyComplete, true)
        XCTAssertEqual(first?.privateCopyComplete, false)
        XCTAssertFalse(lease.isCurrent)
        XCTAssertFalse(fm.fileExists(atPath: f.store.journal.path))
        try fm.moveItem(at: lease.url, to: f.root.appendingPathComponent("obstacle"))
        let retry = await files.eraseUnshared(.journal, in: f.store)
        XCTAssertEqual(retry?.familyComplete, true)
        XCTAssertEqual(retry?.privateCopyComplete, true)
        XCTAssertEqual(try Data(contentsOf: savedCopy), data)
    }
}

final class DiagnosticE5StoreTests: XCTestCase {
    func testSnapshotSerializesWithBothWritersAndRotation() throws {
        let f = try E5ExportFixture(); defer { f.clean() }
        let store = f.store
        let seed = E5ExportFixture.row("lancement", zone: .app)
        try f.put(seed, at: store.journal)
        let old = "2026-01-02T11:59:58Z,0.900,0,0,0,0.40,12.00,256,Lecture"
        try f.put(EnergyLog.header + "\n" + old + "\n", at: store.energy)
        let before = "2026-01-02T11:59:59Z,0.800,0,0,0,0.40,13.00,256,Lecture"
        let after = "2026-01-02T12:00:00Z,0.700,0,0,0,0.40,14.00,256,Lecture"
        let pre = E5ExportFixture.row("carte_ajout", zone: .cartes), post = E5ExportFixture.row("note_creation", zone: .notes)
        let gate = DispatchSemaphore(value: 0)
        final class Cut: @unchecked Sendable {
            let lock = NSLock()
            private var capture: DiagnosticExportCapture?
            func save(_ value: DiagnosticExportCapture?) { lock.withLock { capture = value } }
            func load() -> DiagnosticExportCapture? { lock.withLock { capture } }
        }
        let recorded = Cut()
        store.diskQueue.async {
            XCTAssertEqual(gate.wait(timeout: .now() + 5), .success)
            XCTAssertTrue(store.appendJournal(pre, rotationBytes: 1))
            XCTAssertTrue(store.appendEnergy(before, generation: store.energyRevision, header: EnergyLog.header, limit: 1) { EnergyLog.rotated($0, keeping: $1) })
        }
        // Soumettre la capture entre les écrivains, pas seulement lancer une tâche qui pourrait être planifiée après.
        store.diskQueue.async {
            recorded.save(store.captureExport(energyByteLimit: DiagnosticFiles.energyRotationBytes))
        }
        store.diskQueue.async {
            XCTAssertTrue(store.appendJournal(post, rotationBytes: 1))
            XCTAssertTrue(store.appendEnergy(after, generation: store.energyRevision, header: EnergyLog.header, limit: 1) { EnergyLog.rotated($0, keeping: $1) })
        }
        gate.signal()
        let later = String(decoding: try f.payload().bytes, as: UTF8.self)
        // La file a déjà fait les écritures suivantes : les trois entrées de la première coupure sont immuables.
        let cut = try XCTUnwrap(recorded.load())
        XCTAssertTrue(String(decoding: cut.current.bytes, as: UTF8.self).hasSuffix(pre))
        XCTAssertEqual(cut.previous.bytes, Data(seed.utf8))
        XCTAssertEqual(cut.battery.bytes, Data((EnergyLog.header + "\n" + before + "\n").utf8))
        let text = String(decoding: try DiagnosticExportReport.render(cut, state: E5ExportFixture.state).bytes, as: UTF8.self)
        XCTAssertTrue(text.contains("étape=carte_ajout") && text.contains("étape=lancement") && text.contains(",0.800,"))
        XCTAssertFalse(text.contains("étape=note_creation") || text.contains(",0.700,") || text.contains(",0.900,"))
        XCTAssertTrue(later.contains("étape=note_creation") && later.contains(",0.700,"))
        XCTAssertFalse(later.contains("étape=lancement") || later.contains(",0.800,"))
    }
}

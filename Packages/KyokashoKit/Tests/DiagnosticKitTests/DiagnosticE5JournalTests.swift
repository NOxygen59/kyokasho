// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Darwin
import XCTest
@testable import DiagnosticKit

private struct E5Fixture: Sendable {
    let store: DiagnosticStore
    let now = ISO8601DateFormatter().date(from: "2026-01-02T12:00:00Z")!

    init() throws {
        let fm = FileManager.default
        let root = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? fm.temporaryDirectory
        let folder = root.appendingPathComponent("journal-e5-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        store = DiagnosticStore(folder: folder)
    }

    func cleanup() { try? FileManager.default.removeItem(at: store.folder) }

    func ready() {
        XCTAssertEqual(store.diskQueue.sync { store.migrate(storedRevision: DiagnosticFileMigration.revision) { _ in } }, .ready)
    }

    func write(_ current: String, previous: String? = nil) throws {
        try Data(current.utf8).write(to: store.journal)
        if let previous { try Data(previous.utf8).write(to: store.previousJournal) }
    }

    func read(bytes: Int = DiagnosticJournalPolicy.rotationBytes, rows: Int = DiagnosticJournalAnalysis.lineLimit) throws
        -> DiagnosticJournalAnalysis {
        let capture = store.diskQueue.sync { store.captureJournal(byteLimit: bytes) { now } }
        return try DiagnosticJournalAnalysis(capture, lineLimit: rows)
    }

    func date(_ iso: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: iso)) }
}

final class DiagnosticE5JournalTests: XCTestCase {
    func testHeaderFieldsAndFiltersBeforePagination() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let duplicate = "2026-01-02T11:50:00+0000 [erreur] [mémoire] op=a issue=etape"
        let forged = "2026-01-02T11:40:00Z [info] [app] corps [erreur] [mémoire] issue=erreur"
        let previous = "2026-01-02T11:00:00Z [erreur] [memoire] alias\n\(forged)\n\(duplicate)\n"
        let current = """
        \(duplicate)
        2026-01-02T11:51:00Z [erreur] sans zone [app]
        2026-01-02T11:52:00Z [erreur] [inconnue] [app]
        2026-01-02T11:53:00Z [app] ancienne ligne sans niveau [erreur]
        2026-02-30T11:54:00Z [erreur] [app] date impossible
        2026-01-02T11:55:00Z [alerte] [mémoire] refus
        2026-01-02T11:56:00Z [info] [app] fin

        """
        try fixture.write(current, previous: previous)
        let journal = try fixture.read()
        let selection = DiagnosticJournalAnalysis.Filter(level: .erreur, zone: .known(.memoire))
        let recent = journal.page(filter: selection, size: 2)
        XCTAssertEqual(recent.pageCount, 2)
        XCTAssertEqual(recent.rows.map(\.text), [duplicate, duplicate])
        XCTAssertEqual(recent.rows.map(\.id.source), [.previous, .current])
        XCTAssertEqual(recent.rows.map(\.id.offset), [Int64(previous.utf8.count - duplicate.utf8.count - 1), 0])
        XCTAssertEqual(Set(recent.rows.map(\.id)).count, 2)
        XCTAssertTrue(try XCTUnwrap(journal.page(filter: selection, index: 1, size: 2).rows.first).text.hasSuffix("alias"))
        XCTAssertEqual(journal.page(filter: .init(level: .erreur)).rows.count, 5)
        XCTAssertEqual(journal.page(filter: .init(zone: .unrecognized)).rows.count, 2)
        XCTAssertEqual(journal.page(filter: .init(level: .erreur, zone: .known(.app))).rows.count, 0)
        XCTAssertEqual(journal.page().rows.count, 10, "les lignes non classées restent visibles sans filtre")
        XCTAssertEqual(journal.summary(.hour).undated, 1)
        XCTAssertEqual(journal.summary(.hour).unclassified, 3)
    }

    func testRetainedErrorsWindowAndCoverage() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let previous = """
        2026-01-01T11:59:59.999Z [erreur] [ocr] hors fenêtre
        2026-01-01T21:00:00.000+09:00 [erreur] [ocr] bord 24 h
        2026-01-02T10:59:59.999Z [erreur] [ocr] juste avant 1 h
        2026-01-02T20:00:00.000+09:00 [erreur] [pages] op=a bord 1 h

        """
        let current = """
        2026-01-02T12:00:00.000Z [alerte] [journal] Rotation du journal : l'ancien (100 octets) est dans journal.1.txt
        2026-01-02T11:30:00Z [erreur] [pages] op=a deuxième ligne
        2026-01-02T11:40:00Z [alerte] [pages] issue=erreur
        2026-01-02T11:50:00Z [info] [pages] issue=refus
        2026-01-02T07:00:00-05:00 [erreur] [app] borne haute

        """
        try fixture.write(current, previous: previous)
        let journal = try fixture.read()
        XCTAssertEqual(journal.asOf, fixture.now)
        XCTAssertEqual(journal.summary(.hour).errors, [.init(id: .known(.app), count: 1), .init(id: .known(.pages), count: 2)])
        XCTAssertEqual(journal.summary(.day).errors, [.init(id: .known(.app), count: 1), .init(id: .known(.ocr), count: 2),
                                                     .init(id: .known(.pages), count: 2)])
        XCTAssertFalse(journal.summary(.hour).incomplete, "une note de rotation ne prouve pas une perte ni un saut")
        XCTAssertFalse(journal.summary(.day).incomplete)

        try fixture.write(current + "2026-01-02T12:00:00.001Z [erreur] [app] futur\n", previous: previous)
        let future = try fixture.read().summary(.hour)
        XCTAssertTrue(future.incomplete)
        XCTAssertEqual(future.errors, journal.summary(.hour).errors)

        try fixture.write(current + "2026-01-02T11:59:59Z [alerte] [journal] Lignes perdues : 1 (file pleine), 0 (émises par le journal)\n")
        XCTAssertTrue(try fixture.read().summary(.hour).incomplete, "la note de perte, pas son niveau, marque la couverture")
        try fixture.write(current + "2026-01-02T11:59:59Z [info] [app] retour d'horloge\n")
        XCTAssertTrue(try fixture.read().summary(.hour).incomplete)

        try FileManager.default.removeItem(at: fixture.store.previousJournal)
        let anchor = "2026-01-02T11:00:00Z [info] [app] témoin\n"
        try fixture.write(anchor)
        let noPrevious = try fixture.read()
        XCTAssertEqual(noPrevious.previousStatus, .absent)
        XCTAssertFalse(noPrevious.summary(.hour).incomplete, "le courant couvre la borne")
        XCTAssertTrue(noPrevious.summary(.day).incomplete)
        XCTAssertTrue(noPrevious.summary(.day).errors.isEmpty, "zéro retenu ne dit rien sur le trou")

        try fixture.write(anchor + "2026-01-02T11:30:00Z [alerte] [journal] Rotation du journal : l'ancien (100 octets) est dans journal.1.txt\n")
        XCTAssertTrue(try fixture.read().summary(.hour).incomplete, "le témoin de rotation annonce un précédent manquant")
        try fixture.write(anchor + "2026-01-02T11:30:00Z [erreur] texte sans zone\n")
        let unrecognized = try fixture.read().summary(.hour)
        XCTAssertTrue(unrecognized.incomplete)
        XCTAssertEqual(unrecognized.errors, [.init(id: .unrecognized, count: 1)])

        try fixture.write("")
        XCTAssertEqual(try fixture.read().currentStatus, .empty)
    }

    func testInvalidUTF8IsVisibleButNeitherCountedNorIndexed() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let anchor = "2026-01-01T12:00:00Z [info] [app] début\n"
        let older = "2026-01-02T10:30:00Z [erreur] [app] abîmée "
        let recent = "2026-01-02T11:15:00Z [erreur] [app] abîmée "
        let valid = "2026-01-02T11:16:00Z [erreur] [app] attestée"
        try fixture.write(anchor + valid + "\n")
        let clean = try fixture.read()
        XCTAssertFalse(clean.summary(.hour).incomplete)
        XCTAssertFalse(clean.summary(.day).incomplete)

        let invalidSuffix = Data([0xFF, 10])
        let mixed = Data((anchor + older).utf8) + invalidSuffix + Data(recent.utf8) + invalidSuffix + Data((valid + "\n").utf8)
        try mixed.write(to: fixture.store.journal)
        let journal = try fixture.read()
        let expectedErrors: [DiagnosticJournalAnalysis.ErrorCount] = [.init(id: .known(.app), count: 1)]
        let windows: [(DiagnosticJournalAnalysis.Window, Int)] = [(.hour, 1), (.day, 2)]
        for (window, unclassified) in windows {
            let summary = journal.summary(window)
            XCTAssertEqual(summary.errors, expectedErrors)
            XCTAssertEqual(summary.undated, 0)
            XCTAssertEqual(summary.unclassified, unclassified)
            XCTAssertTrue(summary.incomplete)
        }
        XCTAssertEqual(journal.page().rows.map(\.text), [String(anchor.dropLast()), older + "�", recent + "�", valid])
        XCTAssertEqual(journal.page(filter: .init(level: .erreur)).rows.map(\.text), [valid])
        XCTAssertEqual(journal.page(filter: .init(zone: .known(.app))).rows.map(\.text), [String(anchor.dropLast()), valid])
        XCTAssertEqual(journal.page(filter: .init(level: .erreur, zone: .known(.app))).rows.map(\.text), [valid])
    }

    func testGiantValidLineKeepsClassifiedPreviewButCannotSupplySessionEvidence() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let head = "2026-01-02T11:30:00Z [alerte] [diagnostic] étape=session_precedente_non_cloturee issue=etape generation=2"
        let preview = head + String(repeating: " ", count: 4_096 - head.utf8.count)
        let filter = DiagnosticJournalAnalysis.Filter(level: .alerte, zone: .known(.diagnostic))
        // Le même texte, livré comme ligne entière, est bien un constat. Coupé, il ne prouve rien sur le corps complet.
        try fixture.write(preview + "\n")
        XCTAssertNotNil(try fixture.read().latestSession)
        try fixture.write(preview + String(repeating: " ", count: 8_192) + "age_s=42\n")
        let journal = try fixture.read()
        let row = try XCTUnwrap(journal.page(filter: filter).rows.first)
        XCTAssertEqual(journal.currentStatus, .available, "la ligne entière, LF compris, a été lue")
        XCTAssertEqual(row.text.utf8.count, 4_096)
        XCTAssertEqual(row.text, preview)
        XCTAssertTrue(row.previewTruncated, "commande la mention « Aperçu de ligne coupé »")
        XCTAssertEqual(journal.summary(.day).unclassified, 0)
        XCTAssertNil(journal.latestSession)
    }

    func testLatestRetainedSessionDoesNotTurnUnknownIntoCrash() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let detection = try fixture.date("2026-01-02T10:30:00Z")
        let laterAppend = try fixture.date("2026-01-02T10:20:00Z") // heure revenue en arrière
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 32_400))
        let older = DiagnosticLine.event(.init(.alerte, .diagnostic, "session_precedente_non_cloturee", memoryMB: 123,
                                               counts: [.init("generation", 1), .init("age_s", 42)]), at: detection, timeZone: zone)
        let latest = DiagnosticLine.event(.init(.alerte, .diagnostic, "session_precedente_non_cloturee",
                                                counts: [.init("generation", 2)]), at: laterAppend, timeZone: zone)
        let unrelated = "2026-01-02T10:31:00Z [alerte] [import] op=42 étape=travail_en_cours_avant_arret issue=etape mem=456Mo\n"
        let imitation = "2026-01-02T10:31:01Z [alerte] [diagnostic] texte \(latest)\n"
        try fixture.write(unrelated + imitation, previous: older + "\n")
        let past = try XCTUnwrap(fixture.read().latestSession)
        XCTAssertEqual(past, .init(detectedAt: detection, ageSeconds: 42, memoryMB: 123))
        XCTAssertEqual(DiagnosticJournalAnalysis.Session(launchReport: .none, retained: past), .retained(past))
        XCTAssertEqual(DiagnosticJournalAnalysis.Session(launchReport: .unknown, retained: past), .unknown)
        XCTAssertEqual(DiagnosticJournalAnalysis.Session(launchReport: .notClosed(ageSeconds: 0, memoryMB: 99, generation: 7),
                                                         retained: past), .launch(.init(detectedAt: nil, ageSeconds: 0, memoryMB: 99)))

        try fixture.write(latest + "\n" + unrelated)
        let afterClockChange = try XCTUnwrap(fixture.read().latestSession)
        XCTAssertEqual(afterClockChange, .init(detectedAt: laterAppend, ageSeconds: nil, memoryMB: nil),
                       "l'âge n'est pas recalculé et les travaux non corrélés ne fournissent pas la mémoire")
        try fixture.write(unrelated + imitation, previous: "")
        XCTAssertNil(try fixture.read().latestSession)
        XCTAssertEqual(DiagnosticJournalAnalysis.Session(launchReport: .none, retained: nil), .none)
    }

    @MainActor
    func testCancelledOrStaleReadCannotReplaceCurrentView() async throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        try fixture.write("2026-01-02T11:30:00Z [info] [app] ancien\n")
        let old = try fixture.read()
        var view = DiagnosticReadState<DiagnosticJournalAnalysis>()
        let staleTicket = view.invalidate()
        let recentTicket = view.invalidate()
        try fixture.write("2026-01-02T11:31:00Z [info] [app] nouveau\n")
        let loaded = await fixture.store.readJournal()
        let recent = try XCTUnwrap(loaded)
        XCTAssertTrue(view.publish(recent, for: recentTicket))
        XCTAssertFalse(view.publish(old, for: staleTicket))
        XCTAssertTrue(try XCTUnwrap(view.value?.page().rows.first).text.hasSuffix(" nouveau"))

        let eraseTicket = view.invalidate()
        await fixture.store.readOnDisk { fixture.store.erase(.journal) }
        XCTAssertFalse(view.publish(old, for: eraseTicket, sourceIsCurrent: old.revision == fixture.store.journalRevision))
        XCTAssertNil(view.value)
        let fresh = try fixture.read()
        XCTAssertEqual(fresh.currentStatus, .absent)
        XCTAssertTrue(view.publish(fresh, for: eraseTicket, sourceIsCurrent: fresh.revision == fixture.store.journalRevision))

        let cancelled = Task { @MainActor in
            var state = DiagnosticReadState<DiagnosticJournalAnalysis>()
            let ticket = state.invalidate()
            return state.publish(fresh, for: ticket)
        }
        cancelled.cancel() // la tâche principale enfant ne peut pas précéder cet appel
        let didPublish = await cancelled.value
        XCTAssertFalse(didPublish)
    }
}

final class DiagnosticE5StoreTests: XCTestCase {
    func testBoundsAndFilesMustBeOrdinaryActiveEntries() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        let line = "2026-01-02T11:00:00Z [erreur] [app] synthétique\n"
        try fixture.write(line)
        XCTAssertEqual(try fixture.read().currentStatus, .blocked)
        XCTAssertTrue(try fixture.read().page().rows.isEmpty)
        fixture.ready()
        let isolated = fixture.store.folder.appendingPathComponent("journal-avant-diagnostics.txt")
        try Data(line.utf8).write(to: isolated)
        let partial = "2026-01-02T11:05:00Z [erreur] [app] sans fin"
        try fixture.write(String(repeating: "é", count: 100) + "\n" + line + partial)
        let cut = try fixture.read(bytes: line.utf8.count + partial.utf8.count + 5)
        XCTAssertEqual(cut.currentStatus, .truncated)
        XCTAssertEqual(cut.previousStatus, .absent)
        XCTAssertEqual(cut.page().rows.map(\.text), [String(line.dropLast())])
        XCTAssertEqual(cut.page().rows.map(\.id.offset), [201])
        XCTAssertTrue(cut.summary(.hour).incomplete)
        try fixture.write(String(repeating: "x", count: 100))
        XCTAssertTrue(try fixture.read(bytes: 50).page().rows.isEmpty, "un fragment seul n'est pas une ligne")
        try fixture.write(String(repeating: line, count: 4))
        let indexCut = try fixture.read(rows: 2)
        XCTAssertEqual(indexCut.currentStatus, .truncated)
        XCTAssertEqual(indexCut.page().rows.map(\.id.offset), [2, 3].map { Int64($0 * line.utf8.count) })

        let fm = FileManager.default
        try fm.removeItem(at: fixture.store.journal)
        try fm.createSymbolicLink(at: fixture.store.journal, withDestinationURL: isolated)
        XCTAssertEqual(mkfifo(fixture.store.previousJournal.path, 0o600), 0)
        let unreadable = try fixture.read()
        XCTAssertEqual(unreadable.currentStatus, .unreadable)
        XCTAssertEqual(unreadable.previousStatus, .unreadable)
        XCTAssertTrue(unreadable.page().rows.isEmpty)
        XCTAssertTrue(unreadable.summary(.day).incomplete)

        let link = fixture.store.folder.appendingPathComponent("dossier-lien")
        try fm.createSymbolicLink(at: link, withDestinationURL: fixture.store.folder)
        let other = DiagnosticStore(folder: link)
        XCTAssertEqual(other.diskQueue.sync { other.migrate(storedRevision: DiagnosticFileMigration.revision) { _ in } }, .ready)
        let capture = other.diskQueue.sync { other.captureJournal() }
        XCTAssertEqual(capture.current.status, .unreadable)
        XCTAssertEqual(capture.previous.status, .unreadable)
    }

    func testEnergySummaryReadDoesNotBlockOnSpecialFilesAndKeepsBoundedTail() throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        let store = fixture.store
        let recent = Data("synthèse\n".utf8)
        let old = Data((String(repeating: "x", count: 40) + "\n").utf8)
        try (old + recent).write(to: store.energy)
        func summary() -> Data { store.diskQueue.sync { store.captureEnergyForSummary(byteLimit: recent.count + 4) } }
        XCTAssertTrue(summary().isEmpty, "DEC-07 bloqué")
        fixture.ready()
        XCTAssertEqual(summary(), recent)
        try FileManager.default.removeItem(at: store.energy)
        XCTAssertEqual(mkfifo(store.energy.path, 0o600), 0)
        XCTAssertTrue(summary().isEmpty)
    }

    func testEnergyAppendRejectsFIFOAndLinksWithoutTouchingTheTarget() async throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let store = fixture.store
        let target = store.folder.appendingPathComponent("témoin.csv")
        let unchanged = Data("hors du relevé\n".utf8)
        let generation = store.energyRevision
        try unchanged.write(to: target)
        try FileManager.default.createSymbolicLink(at: store.energy, withDestinationURL: target)
        let rejectedLink = await store.readOnDisk {
            !store.appendEnergy("mesure", generation: generation, header: "entête", limit: 1) { _, _ in
                XCTFail("le lien ne doit pas déclencher de rotation")
                return Data()
            }
        }
        XCTAssertTrue(rejectedLink)
        XCTAssertEqual(try Data(contentsOf: target), unchanged)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: store.energy.path), target.path)
        try FileManager.default.removeItem(at: store.energy)
        try FileManager.default.linkItem(at: target, to: store.energy)
        let rejectedHardLink = await store.readOnDisk {
            !store.appendEnergy("mesure", generation: generation, header: "entête", limit: 1) { _, _ in
                XCTFail("le lien physique ne doit pas déclencher de rotation")
                return Data()
            }
        }
        XCTAssertTrue(rejectedHardLink)
        XCTAssertEqual(try Data(contentsOf: target), unchanged)
        try FileManager.default.removeItem(at: store.energy)
        XCTAssertEqual(mkfifo(store.energy.path, 0o600), 0)

        let completed = expectation(description: "append refuse le FIFO sans lecteur")
        store.diskQueue.async {
            defer { completed.fulfill() }
            XCTAssertFalse(store.appendEnergy("mesure", generation: generation, header: "entête", limit: 1) { _, _ in
                XCTFail("le FIFO ne doit pas déclencher de rotation")
                return Data()
            })
            var entry = stat()
            XCTAssertEqual(lstat(store.energy.path, &entry), 0)
            XCTAssertEqual(entry.st_mode & S_IFMT, S_IFIFO)
        }
        await fulfillment(of: [completed], timeout: 5)
    }

    func testSnapshotSerializesWithBothWritersAndRotation() async throws {
        let fixture = try E5Fixture()
        defer { fixture.cleanup() }
        fixture.ready()
        let store = fixture.store
        let line1 = "2026-01-02T10:00:00Z [info] [app] précédent\n"
        let line2 = "2026-01-02T11:00:00Z [erreur] [pages] avant capture\n"
        let line3 = "2026-01-02T11:30:00Z [erreur] [pages] après capture\n"
        let header = "date,batterie"
        let retained = Data("récente,80\n".utf8)
        let expectedTail = Data([0xA8, 10]) + retained // le suffixe commence au deuxième octet du « è »
        let oversized = Data((header + "\n" + String(repeating: "x", count: 16_384) + "è\n").utf8) + retained
        try oversized.write(to: store.energy)
        let energyAtCapture = Data((header + "\n").utf8) + retained + Data("avant,79\n".utf8)
        let admitted = DispatchSemaphore(value: 0)
        let captured = expectation(description: "capture après les deux rotations")
        let written = expectation(description: "écriture journal admise après la capture")
        store.diskQueue.async {
            guard admitted.wait(timeout: .now() + 5) == .success else { XCTFail("barrière non libérée"); return }
            XCTAssertTrue(store.appendJournal(line1))
            XCTAssertTrue(store.appendJournal(line2, rotationBytes: 1, now: fixture.now))
            var bytesRead = 0
            XCTAssertTrue(store.appendEnergy("avant,79", generation: store.energyRevision, header: header, limit: expectedTail.count * 2, readAt: {
                fd, buffer, count, offset in
                XCTAssertEqual(offset, off_t(oversized.count - expectedTail.count + bytesRead))
                XCTAssertEqual(count, expectedTail.count - bytesRead)
                let transferred = pread(fd, buffer, count, offset)
                if transferred > 0 { bytesRead += transferred }
                return transferred
            }) { data, keep in
                XCTAssertEqual(keep, expectedTail.count)
                XCTAssertEqual(data, expectedTail)
                // Même contrat que EnergyLog.rotated : conserver après le premier LF et réémettre l'en-tête.
                let tail = data.suffix(keep)
                let start = tail.firstIndex(of: 10).map { $0 + 1 } ?? tail.endIndex
                return Data((header + "\n").utf8) + tail[start...]
            })
            XCTAssertEqual(bytesRead, expectedTail.count)
        }
        store.diskQueue.async {
            defer { captured.fulfill() }
            let snapshot = store.captureJournal { fixture.now }
            XCTAssertEqual(snapshot.previous.bytes, Data(line1.utf8))
            let current = String(decoding: snapshot.current.bytes, as: UTF8.self)
            XCTAssertTrue(current.contains("Rotation du journal"))
            XCTAssertTrue(current.hasSuffix(line2))
            XCTAssertFalse(current.contains(line3))
            XCTAssertEqual(try? Data(contentsOf: store.energy), energyAtCapture)
        }
        store.diskQueue.async {
            defer { written.fulfill() }
            XCTAssertTrue(store.appendJournal(line3))
            let after = store.captureJournal { fixture.now }
            XCTAssertTrue(String(decoding: after.current.bytes, as: UTF8.self).hasSuffix(line2 + line3))
            XCTAssertTrue(store.appendEnergy("après,78", generation: store.energyRevision, header: header, limit: 1_000) { _, _ in
                XCTFail("sous le seuil, pas de rotation")
                return Data()
            })
            XCTAssertEqual(try? Data(contentsOf: store.energy), energyAtCapture + Data("après,78\n".utf8))
        }
        admitted.signal() // capture et écriture déjà admises derrière Batterie, sans délai fixe
        await fulfillment(of: [captured, written], timeout: 5, enforceOrder: true)
    }
}

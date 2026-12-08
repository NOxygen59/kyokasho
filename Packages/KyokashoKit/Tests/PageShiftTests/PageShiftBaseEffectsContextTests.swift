// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
import ReaderCore
import XCTest

/// E4 lot L10 : ce que la base ne connaît pas, pour `scripts/comparer_effets_pageshift.py`. Fichier propre à L10 : il
/// n'est pas copié dans la base. Il fournit l'issue E4 de chaque racine (fermeture, fins en trop, lignes) et le Drive
/// **avec** contexte, comme `importFromDrive` (familles Drive et entrelacements rejoués sous `contexte-*`, comparés aux
/// mêmes scénarios sans contexte de la base).
extension PageShiftRecoveryTests: EffectsHeadProbe {
    func dumpE4(_ dest: URL, thrown: Error?) throws {
        let recorder = JourneyRecorder.shared
        var lines = ["action cause=" + (thrown.map { DiagnosticCause.from($0).text } ?? "aucune")]
        for (i, j) in recorder.made.enumerated() {
            let flushed = j.flush()
            lines.append("racine \(i) videe=\(flushed ? 1 : 0) fermee=\(j.isClosed ? 1 : 0) fins_en_trop=\(j.extraFinishes)")
            for (e, _) in recorder.sink.all where e.op == j.op {
                var parts = ["  \(e.step)", e.outcome.rawValue]
                parts += e.counts.map { "\($0.name)=\($0.value)" }
                if e.cause != .aucune { parts.append("cause=\(e.cause.text)") }
                lines.append(parts.joined(separator: " "))
            }
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dest.appendingPathComponent("e4.txt"))
    }

    func driveWithContext<T>(_ model: AppModel, documentId: String, replacement: PageShift.DriveReplacement?,
                             operation: @escaping () async throws -> T) async throws -> T {
        let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
        let context = PageMutationContext()
        do {
            let value = try await PageShift.withDriveReplacement(model, documentId: documentId, replacement: replacement,
                                                                 context: context, operation: operation)
            journey.finish(.returnedDrive(.classify(hadExisting: true, isNew: false, planned: replacement != nil,
                                                    completeReturned: context.completeReturned)), context: context)
            return value
        } catch {
            journey.finish(.thrown(error), context: context)
            throw error
        }
    }

    func newCourseWithContext(_ importer: DocumentImporter, _ source: URL) throws {
        let journey = PageMutationJourney(.drive, make: PageShift.makeJourney)
        let context = PageMutationContext()
        context.markWrites(.importStarted)
        do {
            let r = try importer.importFile(at: source, driveFileId: "fichier-drive", driveRevision: "1")
            journey.finish(.returnedDrive(.classify(hadExisting: false, isNew: r.isNew, planned: false,
                                                    completeReturned: context.completeReturned)), context: context)
        } catch {
            journey.finish(.thrown(error), context: context)
            throw error
        }
    }

    func testEffetsDriveAvecContexteComparesALaBase() async throws {
        guard ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] != nil else {
            throw XCTSkip("comparaison à la base : lancée par scripts/comparer_effets_pageshift.py")
        }
        Self.effectsDriveWithContext = true
        defer { Self.effectsDriveWithContext = false }
        try await runEffectsMatrix(prefix: "contexte-", driveOnly: true)
    }
}

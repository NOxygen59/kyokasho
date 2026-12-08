// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
import ReaderCore
import XCTest

/// E4 lot L10 : ce que la base ne connaît pas, pour `scripts/comparer_effets_pageshift.py`. Fichier propre à L10 : il
/// n'est pas copié dans la base. Il fournit le Drive **avec** contexte, comme `importFromDrive` (familles Drive et
/// entrelacements rejoués sous `contexte-*`, comparés aux mêmes scénarios sans contexte de la base). r8 : aucune lecture
/// E4 ici ; les issues E4 sont prouvées par des essais nommés (P2).
extension PageShiftRecoveryTests: EffectsHeadProbe {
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
        try await runEffectsSeries(prefix: "contexte-", driveOnly: true, mode: "contexte")
    }
}

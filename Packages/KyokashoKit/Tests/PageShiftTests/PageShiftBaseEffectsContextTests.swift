// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import ReaderCore
import XCTest

/// E4 lot L10 : le Drive de l'app passe un `PageMutationContext` ; ses effets sont comparés par
/// `scripts/comparer_effets_pageshift.py` à ceux de la base `ea5c8fe` sans contexte (`drive-contexte-*` contre
/// `drive-*`). Fichier propre à L10 : il n'est pas copié dans la base.
extension PageShiftRecoveryTests {
    func testEffetsDriveAvecContexteComparesALaBase() async throws {
        guard ProcessInfo.processInfo.environment["KYOKASHO_EFFETS_DIR"] != nil else {
            throw XCTSkip("comparaison à la base : lancée par scripts/comparer_effets_pageshift.py")
        }
        let drive = try XCTUnwrap(Self.effectKinds.first { $0.name == "drive" })
        for a in EffectArm.all {
            try await runEffect("drive-contexte-\(a.name)", setup: { try await drive.setup(self, $0, $1, $2) },
                                act: { model, doc, root in
                let plan = try self.drivePlan(root)
                let importer = DocumentImporter(storage: model.storage, database: model.database)
                try await PageShift.withDriveReplacement(model, documentId: doc.id, replacement: plan,
                                                         context: PageMutationContext()) {
                    try importer.replace(documentId: doc.id, withFileAt: plan.source, driveRevision: "rév. 2",
                                         replacingInto: plan.newDocumentId)
                }
            }, arming: { self.arm(a, model: $0, doc: $1) })
        }
    }
}

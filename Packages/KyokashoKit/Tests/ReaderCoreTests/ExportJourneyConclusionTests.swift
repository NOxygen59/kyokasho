// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
@testable import ReaderCore
import XCTest

/// PLAN-DIAG-001 E4 lot L2 (`E4-CONTRAT-v5.md` § 3) : issue de l'export à la fin de sa tâche.
final class ExportJourneyConclusionTests: XCTestCase {
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [DiagnosticEvent] = []
        var report: DiagnosticJourney.Report { { [self] e, _ in lock.withLock { items.append(e) } } }
        var events: [DiagnosticEvent] { lock.withLock { items } }
    }

    func testDecisionTable() {
        let io = NSError(domain: NSCocoaErrorDomain, code: 640)
        typealias C = ExportJourneyConclusion
        // Non coopératif (fichier écrit malgré la fermeture) : fermé, pas un succès.
        XCTAssertEqual(C.decide(replaced: false, closed: true, error: nil, preparationFailed: false), .closed)
        // Coopératif (annulation levée) avec fermeture : fermé.
        XCTAssertEqual(C.decide(replaced: false, closed: true, error: CancellationError(), preparationFailed: false), .closed)
        XCTAssertEqual(C.decide(replaced: false, closed: false, error: CancellationError(), preparationFailed: false), .cancelled)
        // Adoption.
        XCTAssertEqual(C.decide(replaced: false, closed: false, error: nil, preparationFailed: false), .succeeded)
        // Remplacement : priorité, quelle que soit la fin de l'ancien.
        XCTAssertEqual(C.decide(replaced: true, closed: false, error: nil, preparationFailed: false), .replaced)
        XCTAssertEqual(C.decide(replaced: true, closed: true, error: io, preparationFailed: false), .replaced)
        // Panne réelle : fait, même fenêtre fermée.
        // Oracle littéral (A4, `E4-CONTRAT-v5.md` § 6 b) : jamais recalculé par `DiagnosticCause.from`.
        guard case .failed(let failed) = C.decide(replaced: false, closed: true, error: io, preparationFailed: false) else {
            return XCTFail("panne attendue")
        }
        XCTAssertEqual(failed.text, "NSCocoaErrorDomain#640")
        guard case .preparationFailed(let preparation) = C.decide(replaced: false, closed: false, error: io, preparationFailed: true) else {
            return XCTFail("échec de préparation attendu")
        }
        XCTAssertEqual(preparation.text, "NSCocoaErrorDomain#640")
        XCTAssertEqual(C.decide(replaced: false, closed: false, error: URLError(.cancelled), preparationFailed: false), .cancelled)
    }

    func testCloseWritesOneOutcomeWithStep() {
        let sink = Sink()
        let cases: [(ExportJourneyConclusion, DiagnosticOutcome, String)] = [
            (.succeeded, .succes, "export"), (.replaced, .annule, "export_remplace"), (.closed, .annule, "export_ferme"),
            (.cancelled, .annule, "export"), (.preparationFailed(.lecture), .erreur, "export_egalisation"), (.failed(.ecriture), .erreur, "export"),
        ]
        for (conclusion, outcome, step) in cases {
            let j = DiagnosticJourney(.export, "export", report: sink.report, wants: { _ in true }, memory: { nil })
            conclusion.close(j)
            XCTAssertFalse(j.succeed("export"), "une seule issue")
            guard j.flush() else { return XCTFail("remise non finie à temps") }
            let terminal = sink.events.filter { $0.op == j.op && $0.outcome != .debut }
            XCTAssertEqual(terminal.map(\.outcome), [outcome]); XCTAssertEqual(terminal.first?.step.description, step)
        }
    }
}

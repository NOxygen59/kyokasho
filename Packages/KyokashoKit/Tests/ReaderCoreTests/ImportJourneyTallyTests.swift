// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
@testable import ReaderCore
import XCTest

/// PLAN-DIAG-001 E4 lot L1 (`E4-CONTRAT-v2.md` § 3) : issue du parcours d'import décidée par les issues des fichiers.
final class ImportJourneyTallyTests: XCTestCase {
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [DiagnosticEvent] = []
        var report: DiagnosticJourney.Report { { [self] e, _ in lock.withLock { items.append(e) } } }
        var events: [DiagnosticEvent] { lock.withLock { items } }
    }

    func tally(_ files: [ImportJourneyTally.File]) -> ImportJourneyTally {
        var t = ImportJourneyTally(); files.forEach { t.add($0) }; return t
    }

    func testOutcomeTable() {
        let e1 = DiagnosticCause.systeme(domain: NSCocoaErrorDomain, code: 260), e2 = DiagnosticCause.systeme(domain: NSCocoaErrorDomain, code: 513)
        XCTAssertEqual(tally([.imported]).outcome, .success)
        XCTAssertEqual(tally([.reused]).outcome, .success, "PDF identique réutilisé : succès")
        XCTAssertEqual(tally([.duplicate, .failed(e1), .imported]).outcome, .success, "lot mixte avec un résultat utile")
        XCTAssertEqual(tally([.duplicate, .duplicate]).outcome, .refusal)
        XCTAssertEqual(tally([.duplicate, .failed(e1), .failed(e2)]).outcome, .failure(e1), "cause du premier fichier en erreur")
        XCTAssertEqual(tally([.cancelled]).outcome, .cancelled)
        XCTAssertEqual(tally([.cancelled, .failed(e2)]).outcome, .failure(e2))
        XCTAssertEqual(tally([.duplicate, .cancelled]).outcome, .cancelled)
        let t = tally([.imported, .duplicate, .failed(e1), .failed(e2)])
        XCTAssertEqual(t.counts.map(\.value), [4, 2, 1])
        XCTAssertEqual(t.counts.map(\.name.description), ["fichiers", "erreurs", "refus"])
    }

    func testCloseWritesOneParentOutcome() {
        let sink = Sink()
        let e1 = DiagnosticCause.systeme(domain: NSCocoaErrorDomain, code: 260)
        for (files, outcome) in [([ImportJourneyTally.File.imported], DiagnosticOutcome.succes), ([.duplicate], .refus),
                                 ([.cancelled], .annule), ([.failed(e1)], .erreur)] {
            let j = DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil })
            tally(files).close(j)
            XCTAssertTrue(j.isClosed)
            XCTAssertEqual(sink.events.last?.outcome, outcome)
            XCTAssertEqual(sink.events.last?.op, j.op)
        }
        XCTAssertEqual(sink.events.last?.cause, e1)
        XCTAssertEqual(sink.events.filter { $0.outcome == .refus }.first?.cause, .doublon)
    }
}

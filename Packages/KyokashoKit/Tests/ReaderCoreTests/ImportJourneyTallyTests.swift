// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@_spi(Testing) @testable import DiagnosticKit
@testable import ReaderCore
import XCTest

/// PLAN-DIAG-001 E4 lot L1 (`E4-CONTRAT-v4.md` § 3) : issue du parcours d'import décidée par les issues des fichiers.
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
        let e1 = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 260), e2 = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 513)
        XCTAssertEqual(tally([.imported]).outcome, .success)
        XCTAssertEqual(tally([.reused]).outcome, .success, "PDF identique réutilisé : succès")
        XCTAssertEqual(tally([.duplicate, .failed(e1), .imported]).outcome, .success, "lot mixte avec un résultat utile")
        XCTAssertEqual(tally([.duplicate, .duplicate]).outcome, .refusal)
        XCTAssertEqual(tally([.duplicate, .failed(e1), .failed(e2)]).outcome, .failure(e1), "cause du premier fichier en erreur")
        XCTAssertEqual(tally([.cancelled]).outcome, .cancelled)
        XCTAssertEqual(tally([.cancelled, .failed(e2)]).outcome, .failure(e2))
        XCTAssertEqual(tally([.duplicate, .cancelled]).outcome, .cancelled)
        let t = tally([.imported, .duplicate, .failed(e1), .failed(e2)])
        XCTAssertEqual(t.counts.map(\.value), [4, 1, 2, 0, 1])
        XCTAssertEqual(t.counts.map(\.name.description), ["fichiers", "utiles", "erreurs", "annules", "refus"])
    }

    func testCloseWritesOneParentOutcome() {
        let sink = Sink()
        let e1 = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: 260)
        for (files, outcome) in [([ImportJourneyTally.File.imported], DiagnosticOutcome.succes), ([.duplicate], .refus),
                                 ([.cancelled], .annule), ([.failed(e1)], .erreur)] {
            let j = DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil })
            tally(files).close(j)
            guard j.flush() else { return XCTFail("remise non finie à temps") }
            XCTAssertTrue(j.isClosed)
            let terminal = sink.events.filter { $0.op == j.op && $0.outcome != .debut }
            XCTAssertEqual(terminal.map(\.outcome), [outcome], "une seule issue pour cet op")
        }
        XCTAssertEqual(sink.events.last { $0.outcome == .erreur }?.cause, e1)
        XCTAssertEqual(sink.events.filter { $0.outcome == .refus }.first?.cause, .doublon)
    }

    /// Même décision pour l'enfant et le bilan, y compris au-delà du plafond d'enfants écrits.
    func testRecordUsesOneDecisionForChildAndParentBeyondBudget() {
        let sink = Sink()
        let parent = DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil })
        var t = ImportJourneyTally()
        var kids: [DiagnosticJourney] = []
        for _ in 0..<DiagnosticJourney.childBudget { let c = parent.child("import_fichier"); kids.append(c); t.record(.imported, child: c) }
        let tuChild = parent.child("import_fichier")  // tu : au-delà du plafond
        kids.append(tuChild)
        t.record(ImportJourneyTally.file(for: NSError(domain: NSCocoaErrorDomain, code: 260)), child: tuChild)
        let cancelChild = parent.child("import_fichier"); kids.append(cancelChild)
        t.record(ImportJourneyTally.file(for: URLError(.cancelled)), child: cancelChild)
        t.close(parent)
        for flushed in (kids + [parent]) { guard flushed.flush() else { return XCTFail("remise non finie à temps") } }
        XCTAssertEqual(t.counts.map(\.value), [22, 20, 1, 1, 0], "le bilan garde la panne et l'annulation des enfants tus")
        let summary = sink.events.first { $0.op == parent.op && $0.outcome == .succes }
        XCTAssertEqual(summary?.counts.last?.name.description, "enfants_tus")
        XCTAssertEqual(summary?.counts.last?.value, 2)
        XCTAssertFalse(sink.events.contains { $0.op == tuChild.op || $0.op == cancelChild.op }, "enfants tus : aucune ligne")
        for kid in kids.prefix(DiagnosticJourney.childBudget) {
            XCTAssertEqual(sink.events.filter { $0.op == kid.op && $0.outcome != .debut }.count, 1, "une issue par enfant écrit")
        }
        XCTAssertEqual(ImportJourneyTally.file(for: CancellationError()), .cancelled)
    }

    /// Enfant écrit (sous le plafond) : son issue suit la même décision que le bilan (panne, annulation, doublon).
    func testWrittenChildOutcomeMatchesTheDecision() {
        let sink = Sink()
        let parent = DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil })
        var t = ImportJourneyTally()
        let io = NSError(domain: NSCocoaErrorDomain, code: 260)
        let cases: [(ImportJourneyTally.File, DiagnosticOutcome)] = [
            (ImportJourneyTally.file(for: io), .erreur), (ImportJourneyTally.file(for: CancellationError()), .annule),
            (.duplicate, .refus), (.reused, .succes), (.imported, .succes)]
        var kids: [DiagnosticJourney] = []
        for (file, _) in cases { let c = parent.child("import_fichier"); kids.append(c); t.record(file, child: c) }
        t.close(parent)
        for flushed in (kids + [parent]) { guard flushed.flush() else { return XCTFail("remise non finie à temps") } }
        for (kid, (_, expected)) in zip(kids, cases) {
            XCTAssertEqual(sink.events.first { $0.op == kid.op && $0.outcome != .debut }?.outcome, expected)
        }
        XCTAssertEqual(sink.events.first { $0.op == kids[0].op && $0.outcome == .erreur }?.cause, .systeme(domain: .test(NSCocoaErrorDomain), code: 260))
        XCTAssertEqual(sink.events.first { $0.op == kids[2].op && $0.outcome == .refus }?.cause, .doublon)
    }
}

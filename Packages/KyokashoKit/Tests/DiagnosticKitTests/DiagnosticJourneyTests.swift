// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DiagnosticKit

/// PLAN-DIAG-001 E4, socle (`E4-CONTRAT-v3.md` § 2, AV-DIAG-010) : début, étapes ordonnées, une seule issue terminale.
final class DiagnosticJourneyTests: XCTestCase {
    /// Collecteur isolé (verrou), partageable entre fils.
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [(DiagnosticEvent, DiagnosticLevel)] = []
        var report: DiagnosticJourney.Report { { [self] e, l in lock.withLock { items.append((e, l)) } } }
        var events: [DiagnosticEvent] { lock.withLock { items.map(\.0) } }
        var levels: [DiagnosticLevel] { lock.withLock { items.map(\.1) } }
    }

    /// Valeur partagée isolée.
    final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ value: T) { self.value = value }
        var get: T { lock.withLock { value } }
        func set(_ f: (inout T) -> Void) { lock.withLock { f(&value) } }
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 1_000_000_000
        func advance(ms: UInt64) { lock.withLock { value += ms * 1_000_000 } }
        func back(ms: UInt64) { lock.withLock { value -= ms * 1_000_000 } }
        var now: @Sendable () -> UInt64 { { [self] in lock.withLock { value } } }
    }

    private let always: DiagnosticJourney.Wants = { _ in true }

    override func tearDown() { DiagnosticJourney.resetMemoryProviderForTests() }

    func testFieldsStepsAndOneTerminalOutcome() {
        let sink = Sink(), clock = Clock()
        let ref = DiagnosticCenter().ref("document-sentinelle")
        let j = DiagnosticJourney(.export, "export", ref: ref, report: sink.report, wants: always, now: clock.now, memory: { 321 })
        j.step("lecture_annotations", counts: [DiagnosticCount("pages", 3)])
        clock.advance(ms: 42)
        XCTAssertTrue(j.succeed("export"))
        XCTAssertFalse(j.fail("export", NSError(domain: NSCocoaErrorDomain, code: 1)), "deuxième issue ignorée")
        j.step("trop_tard")
        j.flush()
        XCTAssertEqual(j.extraFinishes, 2)
        XCTAssertTrue(j.isClosed)
        let e = sink.events
        XCTAssertEqual(e.map(\.outcome), [.debut, .etape, .succes])
        XCTAssertEqual(sink.levels, [.info, .info, .info])
        XCTAssertEqual(Set(e.compactMap(\.op)), [j.op])
        XCTAssertTrue(e.allSatisfy { $0.zone == .export && $0.ref == ref && $0.parent == nil })
        XCTAssertEqual(e.map(\.step.description), ["export", "lecture_annotations", "export"])
        XCTAssertEqual(e[1].counts.map(\.value), [3])
        XCTAssertNil(e[0].durationMs); XCTAssertNil(e[0].memoryMB); XCTAssertNil(e[1].memoryMB)
        XCTAssertEqual(e[2].durationMs, 42); XCTAssertEqual(e[2].memoryMB, 321)
        XCTAssertEqual(e[2].cause, .aucune)
        let line = DiagnosticLine.event(e[2], at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("[export] op=\(j.op.text) étape=export issue=succes t=42ms mem=321Mo doc="), line)
        XCTAssertFalse(line.contains("sentinelle"), line)
    }

    func testClosedOutcomesLevelsAndTransferProtocol() {
        let sink = Sink()
        var made: [DiagnosticJourney] = []
        func make() -> DiagnosticJourney {
            let j = DiagnosticJourney(.sauvegarde, "s", report: sink.report, wants: always, memory: { nil }); made.append(j); return j
        }
        let repli = DiagnosticEvent.fallback("export_notes_lecture", zone: .export, error: NSError(domain: NSCocoaErrorDomain, code: 257), ref: nil)
        make().fail("s", NSError(domain: NSCocoaErrorDomain, code: 640))
        make().fail("s", CancellationError())
        make().fail("s", NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
        make().fail("s", URLError(.cancelled))
        make().fail("s_sans_exception", cause: .donneesInvalides)
        make().refuse("s_refus", cause: .doublon)
        make().cancel("s_annule")
        make().transfer(repli)
        make().transfer(DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: URLError(.cancelled), ref: nil))
        // Transfert refusé : pas un repli en erreur.
        let refused = make()
        XCTAssertFalse(refused.transfer(DiagnosticEvent(.info, .export, "x", outcome: .succes)))
        XCTAssertFalse(refused.transfer(DiagnosticEvent(.erreur, .export, "x", outcome: .debut)))
        XCTAssertFalse(refused.isClosed, "rien fermé par un transfert refusé")
        refused.cancel("s")
        made.forEach { $0.flush() }
        // Chaque parcours a sa propre file : on lit l'issue de chacun par son `op`.
        let pairs = zip(sink.events, sink.levels)
        let terminal = made.map { j in pairs.first { $0.0.op == j.op && $0.0.outcome != .debut }! }
        XCTAssertEqual(terminal.map(\.0.outcome), [.erreur, .annule, .annule, .annule, .erreur, .refus, .annule, .erreur, .annule, .annule])
        XCTAssertEqual(terminal.map(\.1), [.erreur, .info, .info, .info, .erreur, .info, .info, .erreur, .info, .info])
        XCTAssertEqual(terminal[0].0.cause, .systeme(domain: NSCocoaErrorDomain, code: 640))
        XCTAssertEqual(terminal[4].0.cause, .donneesInvalides)
        XCTAssertEqual(terminal[5].0.cause, .doublon)
        XCTAssertEqual(terminal[7].0.step.description, "export_notes_lecture", "repli E3 transféré : même étape")
        XCTAssertEqual(terminal[7].0.cause, .systeme(domain: NSCocoaErrorDomain, code: 257))
        XCTAssertEqual(terminal[8].0.step.description, "export_cartes_lecture", "annulation URL captée : annule")
        XCTAssertFalse(sink.events.contains { $0.outcome == .repli }, "jamais une issue repli")
    }

    /// Ordre : sous forte concurrence, tout ce qui est remis l'est avant l'issue, et rien après.
    func testConcurrentStepsAndClosingKeepOrder() {
        for _ in 0..<20 {
            let sink = Sink()
            let j = DiagnosticJourney(.ocr, "ocr_page", report: sink.report, wants: always, memory: { nil })
            DispatchQueue.concurrentPerform(iterations: 200) { i in
                if i % 3 == 0 { j.step("lecture") } else if i % 2 == 0 { j.succeed("ocr_page") } else { j.cancel("ocr_page") }
            }
            j.flush()
            let e = sink.events
            XCTAssertEqual(e.first?.outcome, .debut)
            XCTAssertEqual(e.filter { [.succes, .annule].contains($0.outcome) }.count, 1)
            XCTAssertEqual(e.last.map { [.succes, .annule].contains($0.outcome) }, true, "rien après l'issue")
            XCTAssertEqual(e.filter { $0.outcome == .etape }.count + j.extraFinishes, 67 + 132 , "chaque appel compté une fois")
        }
    }

    /// Deux récepteurs qui ferment chacun l'**autre** parcours pendant une étape : pas d'attente cyclique.
    func testReportersClosingEachOtherDoNotDeadlock() {
        let sink = Sink()
        let a = Box<DiagnosticJourney?>(nil), b = Box<DiagnosticJourney?>(nil)
        let reportA: DiagnosticJourney.Report = { e, l in sink.report(e, l); if e.outcome == .etape { b.get?.succeed("b") } }
        let reportB: DiagnosticJourney.Report = { e, l in sink.report(e, l); if e.outcome == .etape { a.get?.succeed("a") } }
        a.set { $0 = DiagnosticJourney(.ocr, "a", report: reportA, wants: always, memory: { nil }) }
        b.set { $0 = DiagnosticJourney(.ocr, "b", report: reportB, wants: always, memory: { nil }) }
        let done = expectation(description: "fini")
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: 2) { i in (i == 0 ? a.get : b.get)?.step("x") }
            a.get?.flush(); b.get?.flush()
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(a.get?.isClosed == true && b.get?.isClosed == true)
        XCTAssertEqual(sink.events.filter { $0.outcome == .succes }.count, 2)
    }

    func testChildrenBudgetSnapshotAtReservationAndLateChildren() {
        let sink = Sink()
        let parent = DiagnosticJourney(.importation, "import", report: sink.report, wants: always, memory: { nil })
        var kids: [DiagnosticJourney] = []
        for _ in 0..<(DiagnosticJourney.childBudget + 3) { kids.append(parent.child("import_fichier")) }
        kids.forEach { $0.succeed("import_fichier") }
        XCTAssertEqual(parent.silencedChildren, 3)
        parent.succeed("import", counts: [DiagnosticCount("fichiers", kids.count)])
        let late = [parent.child("import_fichier"), parent.child("import_fichier")]
        late.forEach { $0.succeed("import_fichier") }
        XCTAssertEqual(parent.lateChildren, 2)
        XCTAssertEqual(parent.silencedChildren, 3, "bilan photographié à la réservation : les tardifs n'y entrent pas")
        (kids + late + [parent]).forEach { $0.flush() }
        let childEvents = sink.events.filter { $0.parent == parent.op }
        XCTAssertEqual(childEvents.count, 2 * DiagnosticJourney.childBudget, "20 enfants écrits ; les tardifs au-delà du plafond sont tus")
        XCTAssertTrue(childEvents.allSatisfy { $0.op != parent.op })
        let summary = sink.events.first { $0.op == parent.op && $0.outcome == .succes }
        XCTAssertEqual(summary?.counts.map(\.name.description), ["fichiers", "enfants_tus"])
        XCTAssertEqual(summary?.counts.map(\.value), [DiagnosticJourney.childBudget + 3, 3])
    }

    func testLateChildUnderBudgetIsWritten() {
        let sink = Sink()
        let parent = DiagnosticJourney(.importation, "import", report: sink.report, wants: always, memory: { nil })
        parent.succeed("import")
        let late = parent.child("import_fichier")
        late.succeed("import_fichier")
        parent.flush(); late.flush()
        XCTAssertEqual(parent.lateChildren, 1)
        XCTAssertEqual(sink.events.filter { $0.parent == parent.op }.map(\.outcome), [.debut, .succes])
    }

    func testMemoryOnlyWhenAdmittedAndNeverZero() {
        let sink = Sink()
        let measured = Box(0)
        let notAdmitted = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info },
                                            memory: { measured.set { $0 += 1 }; return 99 })
        notAdmitted.succeed("e"); notAdmitted.flush()
        XCTAssertNil(sink.events.last?.memoryMB); XCTAssertEqual(measured.get, 0, "niveau non admis : pas de mesure")
        let error = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info },
                                      memory: { measured.set { $0 += 1 }; return 88 })
        error.fail("e", NSError(domain: NSCocoaErrorDomain, code: 4)); error.flush()
        XCTAssertEqual(sink.events.last?.memoryMB, 88); XCTAssertEqual(measured.get, 1)
        let zero = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { 0 })
        zero.succeed("e"); zero.flush()
        XCTAssertNil(sink.events.last?.memoryMB, "mesure en échec (0) : champ absent")
    }

    func testInstalledProviderFirstWinsAndClockGoingBack() {
        DiagnosticJourney.resetMemoryProviderForTests()
        XCTAssertTrue(DiagnosticJourney.installMemoryProvider { 55 })
        XCTAssertFalse(DiagnosticJourney.installMemoryProvider { 66 }, "second refusé")
        let sink = Sink(), clock = Clock()
        let j = DiagnosticJourney(.app, "lancement", report: sink.report, wants: always, now: clock.now)
        clock.back(ms: 5)
        j.succeed("lancement"); j.flush()
        XCTAssertNil(sink.events.last?.durationMs, "horloge qui recule : durée absente")
        XCTAssertEqual(sink.events.last?.memoryMB, 55, "le premier fournisseur gagne")
    }

    /// Réentrance avec un vrai centre : un récepteur qui émet abandonne l'émission (comptée), sans blocage.
    func testReentrantReceiverWithRealCenter() {
        let center = DiagnosticCenter()
        let received = Sink()
        _ = center.install(sink: { e in
            received.report(e, e.level)
            center.emit(.erreur, DiagnosticEvent(.erreur, .diagnostic, "reentree"))
        }, salt: 1)
        center.setDetailed(true)
        let j = DiagnosticJourney(.export, "export", report: { e, l in center.emit(l, e) }, wants: { center.wants($0) }, memory: { nil })
        j.step("ecriture")
        j.succeed("export")
        j.flush()
        XCTAssertEqual(received.events.map(\.outcome), [.debut, .etape, .succes])
        XCTAssertEqual(center.takeReentrantDrops(), 3)
    }

    /// Hors mode diagnostic : seule l'erreur passe ; sans récepteur : rien.
    func testCenterFilteringAndNoReceiver() {
        let center = DiagnosticCenter()
        let received = Sink()
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        let wants: DiagnosticJourney.Wants = { center.wants($0) }
        let noSink = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { 1 })
        noSink.fail("export", NSError(domain: NSCocoaErrorDomain, code: 4)); noSink.flush()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        let ok = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { nil })
        ok.succeed("export"); ok.flush()
        let ko = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { nil })
        ko.fail("export", NSError(domain: NSCocoaErrorDomain, code: 4)); ko.flush()
        XCTAssertEqual(received.events.map(\.outcome), [.erreur])
    }

    func testSentinelErrorDetailsAndFreeDomainNeverRendered() {
        let sink = Sink()
        let errors: [Error] = [
            NSError(domain: NSCocoaErrorDomain, code: 513, userInfo: [NSLocalizedDescriptionKey: "DescriptionSentinelle",
                                                                     NSFilePathErrorKey: "/private/var/LivreSentinelle.pdf"]),
            NSError(domain: "Livre.Sentinelle", code: 9),
        ]
        var journeys: [DiagnosticJourney] = []
        for error in errors {
            let j = DiagnosticJourney(.importation, "import", report: sink.report, wants: always, memory: { nil })
            let child = j.child("import_fichier")
            child.fail("import_fichier", error)
            j.fail("import", cause: .from(error))
            journeys += [j, child]
        }
        journeys.forEach { $0.flush() }
        for e in sink.events {
            let line = DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0))
            for leak in ["Sentinelle", "/private", ".pdf"] { XCTAssertFalse(line.contains(leak), line) }
        }
        XCTAssertTrue(sink.events.contains { $0.cause == .systeme(domain: "autre", code: 9) })
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DiagnosticKit

/// PLAN-DIAG-001 E4, socle (`E4-CONTRAT-v2.md` § 2, AV-DIAG-010) : début, étapes ordonnées, une seule issue terminale.
final class DiagnosticJourneyTests: XCTestCase {
    /// Collecteur isolé (verrou), partageable entre fils.
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [(DiagnosticEvent, DiagnosticLevel)] = []
        var report: DiagnosticJourney.Report { { [self] e, l in lock.withLock { items.append((e, l)) } } }
        var events: [DiagnosticEvent] { lock.withLock { items.map(\.0) } }
        var levels: [DiagnosticLevel] { lock.withLock { items.map(\.1) } }
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 1_000_000_000
        func advance(ms: UInt64) { lock.withLock { value += ms * 1_000_000 } }
        func back(ms: UInt64) { lock.withLock { value -= ms * 1_000_000 } }
        var now: @Sendable () -> UInt64 { { [self] in lock.withLock { value } } }
    }

    private let always: DiagnosticJourney.Wants = { _ in true }

    func testFieldsStepsAndOneTerminalOutcome() {
        let sink = Sink(), clock = Clock()
        let ref = DiagnosticCenter().ref("document-sentinelle")
        let j = DiagnosticJourney(.export, "export", ref: ref, report: sink.report, wants: always, now: clock.now, memory: { 321 })
        j.step("lecture_annotations", counts: [DiagnosticCount("pages", 3)])
        clock.advance(ms: 42)
        XCTAssertTrue(j.succeed("export"))
        XCTAssertFalse(j.fail("export", NSError(domain: NSCocoaErrorDomain, code: 1)), "deuxième issue ignorée")
        j.step("trop_tard")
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

    func testClosedOutcomesAndLevels() {
        let sink = Sink()
        func make() -> DiagnosticJourney { DiagnosticJourney(.sauvegarde, "s", report: sink.report, wants: always, memory: { nil }) }
        make().fail("s", NSError(domain: NSCocoaErrorDomain, code: 640))
        make().fail("s", CancellationError())
        make().fail("s", NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
        make().fail("s", URLError(.cancelled))
        make().fail("s_sans_exception", cause: .donneesInvalides)
        make().refuse("s_refus", cause: .doublon)
        make().cancel("s_annule")
        make().transfer(DiagnosticEvent.fallback("export_notes_lecture", zone: .export, error: NSError(domain: NSCocoaErrorDomain, code: 257), ref: nil))
        let terminal = zip(sink.events, sink.levels).filter { $0.0.outcome != .debut }
        XCTAssertEqual(terminal.map(\.0.outcome), [.erreur, .annule, .annule, .annule, .erreur, .refus, .annule, .erreur])
        XCTAssertEqual(terminal.map(\.1), [.erreur, .info, .info, .info, .erreur, .info, .info, .erreur])
        XCTAssertEqual(terminal[0].0.cause, .systeme(domain: NSCocoaErrorDomain, code: 640))
        XCTAssertEqual(terminal[4].0.cause, .donneesInvalides)
        XCTAssertEqual(terminal[5].0.cause, .doublon)
        XCTAssertEqual(terminal[7].0.step.description, "export_notes_lecture", "événement E3 transféré : même étape")
        XCTAssertEqual(terminal[7].0.cause, .systeme(domain: NSCocoaErrorDomain, code: 257))
        XCTAssertFalse(sink.events.contains { $0.outcome == .repli }, "jamais une issue repli")
    }

    /// Étape contre fermeture avec barrières : une étape acceptée est écrite avant l'issue ; une étape après, ignorée.
    func testAcceptedStepIsWrittenBeforeTheOutcome() {
        let lock = NSLock()
        var order: [DiagnosticOutcome] = []
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let report: DiagnosticJourney.Report = { e, _ in
            if e.outcome == .etape { entered.signal(); release.wait() }   // étape suspendue dans le récepteur
            lock.withLock { order.append(e.outcome) }
        }
        let j = DiagnosticJourney(.ocr, "ocr_page", report: report, wants: always, memory: { nil })
        let stepDone = expectation(description: "étape"), closeDone = expectation(description: "issue")
        DispatchQueue.global().async { j.step("lecture"); stepDone.fulfill() }
        entered.wait()
        DispatchQueue.global().async { j.succeed("ocr_page"); closeDone.fulfill() }
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertTrue(j.isClosed, "issue réservée")
        XCTAssertEqual(lock.withLock { order }, [.debut], "issue pas encore écrite : elle attend l'étape en vol")
        release.signal()
        wait(for: [stepDone, closeDone], timeout: 5)
        XCTAssertEqual(lock.withLock { order }, [.debut, .etape, .succes])
        j.step("apres")
        XCTAssertEqual(lock.withLock { order }.count, 3)
    }

    func testConcurrentClosingEmitsExactlyOnce() {
        let sink = Sink()
        let j = DiagnosticJourney(.ocr, "ocr_page", report: sink.report, wants: always, memory: { nil })
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            if i % 3 == 0 { j.step("lecture") } else if i % 2 == 0 { j.succeed("ocr_page") } else { j.cancel("ocr_page") }
        }
        let e = sink.events
        XCTAssertEqual(e.filter { [.succes, .annule].contains($0.outcome) }.count, 1)
        XCTAssertEqual(e.last.map { [.succes, .annule].contains($0.outcome) }, true, "rien après l'issue")
    }

    func testChildrenParentBudgetAndLateChildren() {
        let sink = Sink()
        let parent = DiagnosticJourney(.importation, "import", report: sink.report, wants: always, memory: { nil })
        var kids: [DiagnosticJourney] = []
        for _ in 0..<(DiagnosticJourney.childBudget + 3) { kids.append(parent.child("import_fichier")) }
        kids.forEach { $0.succeed("import_fichier") }
        XCTAssertEqual(parent.silencedChildren, 3)
        parent.succeed("import", counts: [DiagnosticCount("fichiers", kids.count)])
        let late = parent.child("import_fichier")
        late.succeed("import_fichier")
        XCTAssertEqual(parent.lateChildren, 1)
        let e = sink.events
        let childEvents = e.filter { $0.parent == parent.op }
        XCTAssertEqual(childEvents.count, 2 * DiagnosticJourney.childBudget, "20 enfants écrits (début et issue) ; le tardif est au-delà du plafond")
        XCTAssertEqual(parent.silencedChildren, 4)
        XCTAssertTrue(childEvents.allSatisfy { $0.op != parent.op })
        let summary = e.first { $0.op == parent.op && $0.outcome == .succes }
        XCTAssertEqual(summary?.counts.map(\.name.description), ["fichiers", "enfants_tus"])
        XCTAssertEqual(summary?.counts.map(\.value), [DiagnosticJourney.childBudget + 3, 3])
    }

    func testMemoryOnlyForTerminalWrittenLineAndNeverZero() {
        let sink = Sink()
        let notWritten = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info }, memory: { 99 })
        notWritten.succeed("e")
        XCTAssertNil(sink.events.last?.memoryMB, "ligne info non écrite : pas de mesure")
        var measured = 0
        let error = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info }, memory: { measured += 1; return 88 })
        error.fail("e", NSError(domain: NSCocoaErrorDomain, code: 4))
        XCTAssertEqual(sink.events.last?.memoryMB, 88); XCTAssertEqual(measured, 1)
        let zero = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { 0 })
        zero.succeed("e")
        XCTAssertNil(sink.events.last?.memoryMB, "mesure en échec (0) : champ absent")
    }

    func testInstalledProviderOnceAndClockGoingBack() {
        // Fournisseur global : installé une seule fois (le premier gagne).
        let first = DiagnosticJourney.installMemoryProvider { 55 }
        let second = DiagnosticJourney.installMemoryProvider { 66 }
        XCTAssertFalse(first && second)
        let sink = Sink(), clock = Clock()
        let j = DiagnosticJourney(.app, "lancement", report: sink.report, wants: always, now: clock.now)
        clock.back(ms: 5)
        j.succeed("lancement")
        XCTAssertNil(sink.events.last?.durationMs, "horloge qui recule : durée absente")
        XCTAssertNotNil(sink.events.last?.memoryMB, "fournisseur installé utilisé par défaut")
    }

    /// Réentrance avec un vrai centre : un récepteur qui émet abandonne l'émission (comptée), sans interblocage.
    func testReentrantReceiverWithRealCenter() {
        let center = DiagnosticCenter()
        let lock = NSLock(); var received: [DiagnosticEvent] = []
        _ = center.install(sink: { e in
            lock.withLock { received.append(e) }
            center.emit(.erreur, DiagnosticEvent(.erreur, .diagnostic, "reentree"))
        }, salt: 1)
        center.setDetailed(true)
        let j = DiagnosticJourney(.export, "export", report: { e, l in center.emit(l, e) }, wants: { center.wants($0) }, memory: { nil })
        j.step("ecriture")
        j.succeed("export")
        XCTAssertEqual(lock.withLock { received.map(\.outcome) }, [.debut, .etape, .succes])
        XCTAssertEqual(center.takeReentrantDrops(), 3)
    }

    func testCenterOutsideDiagnosticModeKeepsOnlyErrors() {
        let center = DiagnosticCenter()
        let lock = NSLock(); var received: [DiagnosticEvent] = []
        _ = center.install(sink: { e in lock.withLock { received.append(e) } }, salt: 1)
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        DiagnosticJourney(.export, "export", report: report, wants: { center.wants($0) }, memory: { nil }).succeed("export")
        DiagnosticJourney(.export, "export", report: report, wants: { center.wants($0) }, memory: { nil })
            .fail("export", NSError(domain: NSCocoaErrorDomain, code: 4))
        XCTAssertEqual(lock.withLock { received.map(\.outcome) }, [.erreur])
    }

    func testSentinelErrorDetailsNeverRendered() {
        let sink = Sink()
        let j = DiagnosticJourney(.importation, "import", report: sink.report, wants: always, memory: { nil })
        j.fail("import", NSError(domain: NSCocoaErrorDomain, code: 513, userInfo: [
            NSLocalizedDescriptionKey: "DescriptionSentinelle", NSFilePathErrorKey: "/private/var/LivreSentinelle.pdf"]))
        let line = DiagnosticLine.event(sink.events.last!, at: Date(timeIntervalSince1970: 0))
        for leak in ["Sentinelle", "/private", ".pdf"] { XCTAssertFalse(line.contains(leak), line) }
        XCTAssertTrue(line.contains("issue=erreur cause=NSCocoaErrorDomain#513"), line)
    }
}

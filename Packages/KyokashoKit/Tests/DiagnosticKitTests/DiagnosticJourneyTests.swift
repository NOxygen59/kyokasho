// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@_spi(Testing) @testable import DiagnosticKit

/// PLAN-DIAG-001 E4, socle (`E4-CONTRAT-v4.md` § 2, AV-DIAG-010) : début, étapes ordonnées, une seule issue terminale.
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
        XCTAssertTrue(j.flush(), "remise finie à temps")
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
        made.forEach { XCTAssertTrue($0.flush(), "remise finie à temps") }
        // Chaque parcours a sa propre file : on lit l'issue de chacun par son `op`.
        let pairs = zip(sink.events, sink.levels)
        let terminal = made.map { j in pairs.first { $0.0.op == j.op && $0.0.outcome != .debut }! }
        XCTAssertEqual(terminal.map(\.0.outcome), [.erreur, .annule, .annule, .annule, .erreur, .refus, .annule, .erreur, .annule, .annule])
        XCTAssertEqual(terminal.map(\.1), [.erreur, .info, .info, .info, .erreur, .info, .info, .erreur, .info, .info])
        XCTAssertEqual(terminal[0].0.cause, .systeme(domain: .test(NSCocoaErrorDomain), code: 640))
        XCTAssertEqual(terminal[4].0.cause, .donneesInvalides)
        XCTAssertEqual(terminal[5].0.cause, .doublon)
        XCTAssertEqual(terminal[7].0.step.description, "export_notes_lecture", "repli E3 transféré : même étape")
        XCTAssertEqual(terminal[7].0.cause, .systeme(domain: .test(NSCocoaErrorDomain), code: 257))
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
            XCTAssertTrue(j.flush(), "remise finie à temps")
            let e = sink.events
            XCTAssertEqual(e.first?.outcome, .debut)
            XCTAssertEqual(e.filter { [.succes, .annule].contains($0.outcome) }.count, 1)
            XCTAssertEqual(e.last.map { [.succes, .annule].contains($0.outcome) }, true, "rien après l'issue")
            XCTAssertEqual(e.filter { $0.outcome == .etape }.count + j.extraFinishes, 67 + 132 , "chaque appel compté une fois")
        }
    }

    /// Deux récepteurs qui ferment chacun l'**autre** parcours pendant une étape, après un rendez-vous (les deux étapes sont
    /// en cours de remise en même temps) : pas d'attente cyclique ; attentes toutes bornées.
    func testReportersClosingEachOtherDoNotDeadlock() {
        let sink = Sink()
        let aReady = DispatchSemaphore(value: 0), bReady = DispatchSemaphore(value: 0)
        let ends = expectation(description: "deux issues remises"); ends.expectedFulfillmentCount = 2
        let rendezvous = Box(true)
        let a = Box<DiagnosticJourney?>(nil), b = Box<DiagnosticJourney?>(nil)
        func reporter(_ me: DispatchSemaphore, _ other: DispatchSemaphore, closes target: Box<DiagnosticJourney?>) -> DiagnosticJourney.Report {
            { e, l in
                sink.report(e, l)
                if e.outcome == .succes { ends.fulfill() }
                guard e.outcome == .etape else { return }
                me.signal()
                rendezvous.set { ok in ok = ok && other.wait(timeout: .now() + 2) == .success }
                target.get?.succeed("autre")
            }
        }
        a.set { $0 = DiagnosticJourney(.ocr, "a", report: reporter(aReady, bReady, closes: b), wants: always, memory: { nil }) }
        b.set { $0 = DiagnosticJourney(.ocr, "b", report: reporter(bReady, aReady, closes: a), wants: always, memory: { nil }) }
        a.get?.step("x"); b.get?.step("x")
        wait(for: [ends], timeout: 5)
        XCTAssertTrue(rendezvous.get, "les deux étapes se sont rencontrées pendant leur remise")
        XCTAssertEqual(sink.events.filter { $0.outcome == .succes }.count, 2)
        a.set { $0 = nil }; b.set { $0 = nil }   // rompt les références croisées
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
        (kids + late + [parent]).forEach { XCTAssertTrue($0.flush(), "remise finie à temps") }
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
        XCTAssertTrue(parent.flush(), "remise finie à temps"); XCTAssertTrue(late.flush(), "remise finie à temps")
        XCTAssertEqual(parent.lateChildren, 1)
        XCTAssertEqual(sink.events.filter { $0.parent == parent.op }.map(\.outcome), [.debut, .succes])
    }

    func testMemoryOnlyWhenAdmittedAndNeverZero() {
        let sink = Sink()
        let measured = Box(0)
        let notAdmitted = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info },
                                            memory: { measured.set { $0 += 1 }; return 99 })
        notAdmitted.succeed("e"); XCTAssertTrue(notAdmitted.flush(), "remise finie à temps")
        XCTAssertNil(sink.events.last?.memoryMB); XCTAssertEqual(measured.get, 0, "niveau non admis : pas de mesure")
        let error = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info },
                                      memory: { measured.set { $0 += 1 }; return 88 })
        error.fail("e", NSError(domain: NSCocoaErrorDomain, code: 4)); XCTAssertTrue(error.flush(), "remise finie à temps")
        XCTAssertEqual(sink.events.last?.memoryMB, 88); XCTAssertEqual(measured.get, 1)
        let zero = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { 0 })
        zero.succeed("e"); XCTAssertTrue(zero.flush(), "remise finie à temps")
        XCTAssertNil(sink.events.last?.memoryMB, "mesure en échec (0) : champ absent")
    }

    func testInstalledProviderFirstWinsAndClockGoingBack() {
        DiagnosticJourney.resetMemoryProviderForTests()
        XCTAssertTrue(DiagnosticJourney.installMemoryProvider { 55 })
        XCTAssertFalse(DiagnosticJourney.installMemoryProvider { 66 }, "second refusé")
        let sink = Sink(), clock = Clock()
        let j = DiagnosticJourney(.app, "lancement", report: sink.report, wants: always, now: clock.now)
        clock.back(ms: 5)
        j.succeed("lancement"); XCTAssertTrue(j.flush(), "remise finie à temps")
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
        XCTAssertTrue(j.flush(), "remise finie à temps")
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
        noSink.fail("export", NSError(domain: NSCocoaErrorDomain, code: 4)); XCTAssertTrue(noSink.flush(), "remise finie à temps")
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        let ok = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { nil })
        ok.succeed("export"); XCTAssertTrue(ok.flush(), "remise finie à temps")
        let ko = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { nil })
        ko.fail("export", NSError(domain: NSCocoaErrorDomain, code: 4)); XCTAssertTrue(ko.flush(), "remise finie à temps")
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
        journeys.forEach { XCTAssertTrue($0.flush(), "remise finie à temps") }
        for e in sink.events {
            let line = DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0))
            for leak in ["Sentinelle", "/private", ".pdf"] { XCTAssertFalse(line.contains(leak), line) }
        }
        XCTAssertTrue(sink.events.contains { $0.cause == .systeme(domain: .test("autre"), code: 9) })
    }

    /// Mémoire avec un vrai centre : sans récepteur ou hors mode pour une `info`, aucune mesure ; une erreur hors mode,
    /// une mesure.
    func testMemoryMeasuredOnlyWhenCenterAdmits() {
        let center = DiagnosticCenter()
        let calls = Box(0)
        let measure: @Sendable () -> Int? = { calls.set { $0 += 1 }; return 12 }
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        let wants: DiagnosticJourney.Wants = { center.wants($0) }
        let noReceiver = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        noReceiver.fail("e", NSError(domain: NSCocoaErrorDomain, code: 1)); XCTAssertTrue(noReceiver.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 0, "sans récepteur : pas de mesure")
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        let info = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        info.succeed("e"); XCTAssertTrue(info.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 0, "hors mode : info non admise, pas de mesure")
        let error = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        error.fail("e", NSError(domain: NSCocoaErrorDomain, code: 1)); XCTAssertTrue(error.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 1); XCTAssertEqual(received.events.last?.memoryMB, 12)
        center.setDetailed(true)
        let manual = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        manual.succeed("e"); XCTAssertTrue(manual.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 2, "mode manuel : info admise, mesurée")
    }

    /// Bascule du mode **entre la réservation et la remise** : l'admission est photographiée à la remise.
    func testModeSwitchBetweenReservationAndDelivery() {
        let center = DiagnosticCenter()
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        center.setDetailed(true)
        let calls = Box(0)
        let hold = DispatchSemaphore(value: 0)
        let released = Box(false)
        let report: DiagnosticJourney.Report = { e, l in
            if e.outcome == .etape { released.set { $0 = hold.wait(timeout: .now() + 2) == .success } }   // retient la file
            center.emit(l, e)
        }
        let j = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: { calls.set { $0 += 1 }; return 5 })
        j.step("ecriture")
        XCTAssertTrue(j.succeed("e"), "issue réservée pendant que l'étape est retenue")
        center.setDetailed(false)
        hold.signal()
        XCTAssertTrue(j.flush(), "remise finie à temps")
        XCTAssertTrue(released.get, "la file a bien été retenue puis relâchée par le test (pas par l'échéance)")
        XCTAssertEqual(calls.get, 0, "à la remise, l'info n'est plus admise : pas de mesure")
        XCTAssertFalse(received.events.contains { $0.outcome == .succes }, "et le centre ne l'écrit pas")
    }

    /// Provenance jusqu'au rendu : cause explicite, transfert, refus, `CustomNSError`.
    func testExplicitCausesCannotCarryAFreeDomain() {
        struct Custom: Error, CustomNSError { static var errorDomain: String { "Livre.Sentinelle" }; var errorCode: Int { 4 } }
        let sink = Sink()
        let explicit = DiagnosticCause.systeme(domain: .test("Livre.Sentinelle"), code: 7)
        var js: [DiagnosticJourney] = []
        func make() -> DiagnosticJourney { let j = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { nil }); js.append(j); return j }
        make().fail("e", cause: explicit)
        make().refuse("e", cause: explicit)
        make().transfer(DiagnosticEvent(.erreur, .export, "export_notes_lecture", outcome: .repli, cause: explicit))
        make().fail("e", Custom())
        let parent = make(); let child = parent.child("f"); js.append(child)
        child.fail("f", cause: explicit); parent.fail("e", cause: explicit)
        js.forEach { XCTAssertTrue($0.flush(), "remise finie à temps") }
        XCTAssertGreaterThan(sink.events.filter { $0.outcome != .debut }.count, 5)
        for e in sink.events {
            let line = DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0))
            XCTAssertFalse(line.contains("Sentinelle"), line)
        }
        guard case .systeme(let domain, let code) = DiagnosticCause.from(Custom()) else { return XCTFail() }
        XCTAssertTrue(domain.raw.hasSuffix("Custom"), "identité tirée du type, pas du domaine fourni : \(domain.raw)"); XCTAssertEqual(code, 4)
    }

    func testCancellationCauseIsUnifiedAcrossEntries() {
        let sink = Sink()
        let urlCancel = DiagnosticCause.from(URLError(.cancelled))
        let j1 = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { nil })
        j1.fail("e", cause: urlCancel)
        let j2 = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { nil })
        j2.fail("e", URLError(.cancelled))
        XCTAssertTrue(j1.flush(), "remise finie à temps"); XCTAssertTrue(j2.flush(), "remise finie à temps")
        XCTAssertEqual(sink.events.filter { $0.outcome == .annule }.count, 2)
    }

    // MARK: E4 option A, A1 (AV-DIAG-011)

    /// Une erreur qui **déclare** un domaine (même système, même à préfixe approuvé) garde l'identité de son type ; un
    /// `NSError` libre à préfixe approuvé devient `autre`. Les vrais domaines système (classe `NSError`, types pont) restent.
    func testDeclaredDomainNeverReplacesTypeIdentity() {
        struct ClaimsCocoa: Error, CustomNSError { static var errorDomain: String { NSCocoaErrorDomain }; var errorCode: Int { 4 } }
        struct ClaimsApp: Error, CustomNSError { static var errorDomain: String { "Kyokasho.Sentinelle" }; var errorCode: Int { 5 } }
        guard case .systeme(let cocoa, 4) = DiagnosticCause.from(ClaimsCocoa()) else { return XCTFail() }
        XCTAssertTrue(cocoa.raw.hasSuffix("ClaimsCocoa"), cocoa.raw)
        XCTAssertNotEqual(cocoa.raw, NSCocoaErrorDomain)
        guard case .systeme(let app, 5) = DiagnosticCause.from(ClaimsApp()) else { return XCTFail() }
        XCTAssertFalse(app.raw.contains("Sentinelle"), app.raw)
        XCTAssertEqual(DiagnosticCause.from(NSError(domain: "Kyokasho.Sentinelle", code: 6)).text, "autre#6")
        XCTAssertEqual(DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: 4)).text, "NSCocoaErrorDomain#4")
        XCTAssertEqual(DiagnosticCause.from(CocoaError(.fileNoSuchFile)).text, "NSCocoaErrorDomain#4")
        XCTAssertEqual(DiagnosticCause.from(POSIXError(.ENOENT)).text, "NSPOSIXErrorDomain#2")
        XCTAssertEqual(DiagnosticCause.from(URLError(.timedOut)).text, "NSURLErrorDomain#\(URLError.timedOut.rawValue)")
    }

    /// Annulation Cocoa et URL : levée, cause explicite, repli capté transféré → `annule` sans cause, une issue par `op`.
    func testCocoaAndURLCancellationAreCancelledOnEveryEntry() {
        let sink = Sink()
        let cocoa = DiagnosticCause.systeme(domain: .test(NSCocoaErrorDomain), code: NSUserCancelledError)
        let url = DiagnosticCause.from(URLError(.cancelled))
        var js: [DiagnosticJourney] = []
        func make() -> DiagnosticJourney { let j = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { nil }); js.append(j); return j }
        XCTAssertTrue(make().fail("e", NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)))
        XCTAssertTrue(make().fail("e", CocoaError(.userCancelled)))
        XCTAssertTrue(make().fail("e", URLError(.cancelled)))
        for cause in [cocoa, url] {
            XCTAssertTrue(make().fail("e", cause: cause))
            XCTAssertTrue(make().transfer(DiagnosticEvent(.erreur, .export, "export_cartes_lecture", outcome: .repli, cause: cause)))
        }
        js.forEach { XCTAssertTrue($0.flush(), "remise finie à temps") }
        for j in js {
            let ends = sink.events.filter { $0.op == j.op && $0.outcome != .debut }
            XCTAssertEqual(ends.map(\.outcome), [.annule], "une issue annule par op")
            XCTAssertEqual(ends.first?.cause, .aucune)
            XCTAssertEqual(ends.first?.level, .info)
        }
        XCTAssertTrue(cocoa.isCancellation); XCTAssertTrue(url.isCancellation)
        XCTAssertFalse(DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: 4)).isCancellation)
        XCTAssertFalse(DiagnosticCause.from(URLError(.timedOut)).isCancellation)
        XCTAssertEqual(url.text, "NSURLErrorDomain#-999", "le texte des replis E3 ne change pas")
    }

    /// Regroupement E3 par `cause.text` : deux domaines libres (même à préfixe approuvé) de même numéro → même texte ;
    /// autre numéro → distincts.
    func testFreeDomainsGroupByCodeOnly() {
        let a = DiagnosticCause.from(NSError(domain: "Kyokasho.Export", code: 3))
        let b = DiagnosticCause.from(NSError(domain: "ReaderCore.Livre", code: 3))
        let c = DiagnosticCause.from(NSError(domain: "Kyokasho.Export", code: 4))
        XCTAssertEqual(a.text, b.text); XCTAssertEqual(a, b)
        XCTAssertNotEqual(a.text, c.text)
    }

    /// Fenêtre automatique avec horloge injectée : active, l'`info` est mesurée et écrite ; expirée, ni mesure ni ligne.
    func testMemoryFollowsAutomaticWindowWithInjectedClock() {
        let clock = Box(Date(timeIntervalSince1970: 1_000))
        let center = DiagnosticCenter(now: { clock.get })
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        center.setAutoDetail(.starting(at: clock.get))
        let calls = Box(0)
        let measure: @Sendable () -> Int? = { calls.set { $0 += 1 }; return 7 }
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        let active = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: measure)
        active.succeed("e"); XCTAssertTrue(active.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 1); XCTAssertEqual(received.events.last { $0.op == active.op }?.memoryMB, 7)
        clock.set { $0 = $0.addingTimeInterval(DiagnosticDetailWindow.duration + 1) }
        let expired = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: measure)
        expired.succeed("e"); XCTAssertTrue(expired.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 1, "fenêtre expirée : pas de mesure")
        XCTAssertFalse(received.events.contains { $0.op == expired.op }, "ni ligne")
    }

    /// Changement **après** la photographie (`wants` vrai, mesure faite) et **avant** `emit` : le centre refiltre, la ligne
    /// n'est pas écrite ; une mesure faite n'impose pas la remise.
    func testChangeAfterSnapshotBeforeEmitDropsTheLine() {
        let center = DiagnosticCenter()
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        center.setDetailed(true)
        let calls = Box(0)
        let wants: DiagnosticJourney.Wants = { level in
            let admitted = center.wants(level)
            if level == .info { center.setDetailed(false) }   // bascule juste après la photographie
            return admitted
        }
        let j = DiagnosticJourney(.export, "e", report: { e, l in center.emit(l, e) }, wants: wants,
                                  memory: { calls.set { $0 += 1 }; return 9 })
        j.succeed("e"); XCTAssertTrue(j.flush(), "remise finie à temps")
        XCTAssertEqual(calls.get, 1, "mesure faite à la photographie")
        XCTAssertFalse(received.events.contains { $0.op == j.op && $0.outcome == .succes }, "mais la ligne n'est pas écrite")
    }

    /// De vraies erreurs (domaines déclarés, `NSError` libres à préfixe approuvé, annulations) jusqu'aux **octets** des
    /// fichiers partageables d'un magasin jetable : aucune sentinelle.
    func testSentinelsNeverReachShareableJournalBytes() throws {
        struct ClaimsApp: Error, CustomNSError { static var errorDomain: String { "Kyokasho.Sentinelle" }; var errorCode: Int { 5 } }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("a1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DiagnosticStore(folder: folder)
        XCTAssertEqual(store.migrate(storedRevision: 0) { _ in }, .ready)
        let center = DiagnosticCenter()
        _ = center.install(sink: { e in _ = store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0)) + "\n") }, salt: 1)
        center.setDetailed(true)
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        let free = NSError(domain: "Kyokasho.Sentinelle", code: 6, userInfo: [NSLocalizedDescriptionKey: "TitreSentinelle"])
        var js: [DiagnosticJourney] = []
        func make() -> DiagnosticJourney { let j = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: { nil }); js.append(j); return j }
        make().fail("e", ClaimsApp())
        make().fail("e", free)
        make().fail("e", cause: .from(free))
        make().refuse("e", cause: .from(ClaimsApp()))
        make().transfer(DiagnosticEvent(.erreur, .export, "export_notes_lecture", outcome: .repli, cause: .from(free)))
        let parent = make(); let child = parent.child("f"); js.append(child)
        child.fail("f", ClaimsApp()); parent.fail("e", free)
        js.forEach { XCTAssertTrue($0.flush(), "remise finie à temps") }
        let bytes = try store.shareable().map { try Data(contentsOf: $0) }.reduce(Data(), +)
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertTrue(text.contains("autre#6"), text)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains("erreur") }.count >= 6, true, text)
        XCTAssertFalse(text.contains("Sentinelle"), text)
    }
}

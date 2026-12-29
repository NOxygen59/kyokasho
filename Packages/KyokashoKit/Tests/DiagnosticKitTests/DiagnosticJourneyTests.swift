// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DiagnosticKit

/// PLAN-DIAG-001 E4, socle (`E4-CONTRAT-v5.md` § 1, AV-DIAG-010) : début, étapes ordonnées, une seule issue terminale.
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

    /// Moniteur (1.9.1) : dernière durée d'un parcours **réussi**, même journal coupé ; un échec, un arrêt ou un enfant n'en laissent pas.
    func testLastDurationIsKeptForSuccessfulRootsOnly() {
        let clock = Clock()
        func journey(_ step: StaticString) -> DiagnosticJourney {
            DiagnosticJourney(.lecteur, step, report: { _, _ in }, wants: { _ in false }, now: clock.now)
        }
        XCTAssertNil(DiagnosticJourney.lastDurationMs("essai_duree"))
        let first = journey("essai_duree")
        clock.advance(ms: 800)
        first.succeed("essai_duree_fin")
        XCTAssertEqual(DiagnosticJourney.lastDurationMs("essai_duree"), 800, "rangée sous le nom du début")
        XCTAssertNil(DiagnosticJourney.lastDurationMs("essai_duree_fin"))
        for end in [{ $0.cancel("essai_duree") }, { $0.refuse("essai_duree") },
                    { $0.fail("essai_duree", cause: .lecture) }] as [(DiagnosticJourney) -> Bool] {
            let other = journey("essai_duree")
            clock.advance(ms: 5)
            XCTAssertTrue(end(other))
        }
        let parent = journey("essai_duree_parent"), child = parent.child("essai_duree")
        clock.advance(ms: 7)
        child.succeed("essai_duree")
        XCTAssertEqual(DiagnosticJourney.lastDurationMs("essai_duree"), 800)
        let late = journey("essai_duree")
        clock.advance(ms: 45)
        late.succeed("essai_duree")
        late.succeed("essai_duree")
        XCTAssertEqual(DiagnosticJourney.lastDurationMs("essai_duree"), 45, "la dernière remplace")
        let backwards = journey("essai_duree")
        clock.back(ms: 10)
        backwards.succeed("essai_duree")
        XCTAssertEqual(DiagnosticJourney.lastDurationMs("essai_duree"), 45, "horloge qui recule : rien d'inventé")
    }

    func testFieldsStepsAndOneTerminalOutcome() {
        let sink = Sink(), clock = Clock()
        let ref = DiagnosticCenter().ref("document-sentinelle")
        let j = DiagnosticJourney(.export, "export", ref: ref, report: sink.report, wants: always, now: clock.now, memory: { 321 })
        j.step("lecture_annotations", counts: [DiagnosticCount("pages", 3)])
        clock.advance(ms: 42)
        XCTAssertTrue(j.succeed("export"))
        XCTAssertFalse(j.fail("export", NSError(domain: NSCocoaErrorDomain, code: 1)), "deuxième issue ignorée")
        j.step("trop_tard")
        guard j.flush() else { return XCTFail("remise non finie à temps") }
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
        for j in made { guard j.flush() else { return XCTFail("remise non finie à temps") } }
        // Chaque parcours a sa propre file : on lit l'issue de chacun par son `op`.
        let pairs = zip(sink.events, sink.levels)
        let found = made.map { j in pairs.first { $0.0.op == j.op && $0.0.outcome != .debut } }
        guard found.allSatisfy({ $0 != nil }) else { return XCTFail("issue manquante") }
        let terminal = found.compactMap { $0 }
        XCTAssertEqual(terminal.map(\.0.outcome), [.erreur, .annule, .annule, .annule, .erreur, .refus, .annule, .erreur, .annule, .annule])
        XCTAssertEqual(terminal.map(\.1), [.erreur, .info, .info, .info, .erreur, .info, .info, .erreur, .info, .info])
        XCTAssertEqual(terminal[0].0.cause, .from(NSError(domain: NSCocoaErrorDomain, code: 640)))
        XCTAssertEqual(terminal[4].0.cause, .donneesInvalides)
        XCTAssertEqual(terminal[5].0.cause, .doublon)
        XCTAssertEqual(terminal[7].0.step.description, "export_notes_lecture", "repli E3 transféré : même étape")
        XCTAssertEqual(terminal[7].0.cause, .from(NSError(domain: NSCocoaErrorDomain, code: 257)))
        XCTAssertEqual(terminal[8].0.step.description, "export_cartes_lecture", "annulation URL captée : annule")
        XCTAssertFalse(sink.events.contains { $0.outcome == .repli }, "jamais une issue repli")
    }

    /// Ordre : sous forte concurrence, tout ce qui est remis l'est avant l'issue, et rien après.
    func testConcurrentStepsAndClosingKeepOrder() {
        for _ in 0..<20 {
            let sink = Sink()
            let j = DiagnosticJourney(.ocr, "ocr_page", report: sink.report, wants: always, memory: { nil })
            // L'exercice tourne **hors** du fil qui attend : un appel bloqué ferait échouer le test à l'échéance (A1, cond. 6).
            let done = expectation(description: "appels concurrents rendus")
            DispatchQueue.global().async {
                DispatchQueue.concurrentPerform(iterations: 200) { i in
                    if i % 3 == 0 { j.step("lecture") } else if i % 2 == 0 { j.succeed("ocr_page") } else { j.cancel("ocr_page") }
                }
                done.fulfill()
            }
            guard XCTWaiter().wait(for: [done], timeout: 10) == .completed else { return XCTFail("appels bloqués") }
            guard j.flush() else { return XCTFail("remise non finie à temps") }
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
        let started = expectation(description: "étapes demandées")
        DispatchQueue.global().async { a.get?.step("x"); b.get?.step("x"); started.fulfill() }
        guard XCTWaiter().wait(for: [started, ends], timeout: 5) == .completed else { return XCTFail("attente cyclique") }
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
        for flushed in (kids + late + [parent]) { guard flushed.flush() else { return XCTFail("remise non finie à temps") } }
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
        guard parent.flush() else { return XCTFail("remise non finie à temps") }; guard late.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(parent.lateChildren, 1)
        XCTAssertEqual(sink.events.filter { $0.parent == parent.op }.map(\.outcome), [.debut, .succes])
    }

    /// Remarque GLM n° 2 (`E4-CONTRAT-v5.md` § 1, A4 e) : frontière exacte. Budget rempli **avant** la fermeture, aucun
    /// enfant tu ; le premier enfant au-delà, créé **après** la fermeture, est tu (ni début ni issue), compté seulement dans
    /// `lateChildren`, jamais dans `silencedChildren` ni dans le bilan déjà réservé.
    func testFirstLateChildBeyondBudgetIsSilentAndOnlyLate() {
        let sink = Sink()
        let parent = DiagnosticJourney(.importation, "import", report: sink.report, wants: always, memory: { nil })
        let kids = (0..<DiagnosticJourney.childBudget).map { _ in parent.child("import_fichier") }
        kids.forEach { $0.succeed("import_fichier") }
        XCTAssertEqual(parent.silencedChildren, 0, "budget rempli exactement : aucun tu")
        XCTAssertTrue(parent.succeed("import"))
        let beyond = parent.child("import_fichier")
        XCTAssertTrue(beyond.succeed("import_fichier"), "l'enfant tu réserve quand même son issue (rien n'est remis)")
        XCTAssertEqual(parent.lateChildren, 1)
        XCTAssertEqual(parent.silencedChildren, 0, "un tardif n'entre jamais dans les tus")
        for flushed in kids + [beyond, parent] { guard flushed.flush() else { return XCTFail("remise non finie à temps") } }
        XCTAssertEqual(sink.events.filter { $0.op == beyond.op }.count, 0, "ni début ni issue du tardif au-delà du budget")
        XCTAssertEqual(sink.events.filter { $0.parent == parent.op }.count, 2 * DiagnosticJourney.childBudget)
        let summary = sink.events.filter { $0.op == parent.op && $0.outcome == .succes }
        XCTAssertEqual(summary.count, 1)
        XCTAssertEqual(summary.first?.counts.map(\.name.description), [], "pas d'enfants_tus sur le bilan")
    }

    func testMemoryOnlyWhenAdmittedAndNeverZero() {
        let sink = Sink()
        let measured = Box(0)
        let notAdmitted = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info },
                                            memory: { measured.set { $0 += 1 }; return 99 })
        notAdmitted.succeed("e"); guard notAdmitted.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertNil(sink.events.last?.memoryMB); XCTAssertEqual(measured.get, 0, "niveau non admis : pas de mesure")
        let error = DiagnosticJourney(.export, "e", report: sink.report, wants: { $0 != .info },
                                      memory: { measured.set { $0 += 1 }; return 88 })
        error.fail("e", NSError(domain: NSCocoaErrorDomain, code: 4)); guard error.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(sink.events.last?.memoryMB, 88); XCTAssertEqual(measured.get, 1)
        let zero = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { 0 })
        zero.succeed("e"); guard zero.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertNil(sink.events.last?.memoryMB, "mesure en échec (0) : champ absent")
    }

    func testInstalledProviderFirstWinsAndClockGoingBack() {
        DiagnosticJourney.resetMemoryProviderForTests()
        XCTAssertTrue(DiagnosticJourney.installMemoryProvider { 55 })
        XCTAssertFalse(DiagnosticJourney.installMemoryProvider { 66 }, "second refusé")
        let sink = Sink(), clock = Clock()
        let j = DiagnosticJourney(.app, "lancement", report: sink.report, wants: always, now: clock.now)
        clock.back(ms: 5)
        j.succeed("lancement"); guard j.flush() else { return XCTFail("remise non finie à temps") }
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
        // Déclencheurs hors du fil qui attend ; après un échec d'attente, on sort **sans** relire le centre (son verrou
        // pourrait être tenu par une remise bloquée : condition 6 de la revue R2 d'A1).
        let triggered = expectation(description: "déclencheurs rendus")
        DispatchQueue.global().async { j.step("ecriture"); j.succeed("export"); triggered.fulfill() }
        guard XCTWaiter().wait(for: [triggered], timeout: 5) == .completed else { return XCTFail("déclencheurs bloqués") }
        guard j.flush() else { return XCTFail("remise non finie à temps") }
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
        noSink.fail("export", NSError(domain: NSCocoaErrorDomain, code: 4)); guard noSink.flush() else { return XCTFail("remise non finie à temps") }
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        let ok = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { nil })
        ok.succeed("export"); guard ok.flush() else { return XCTFail("remise non finie à temps") }
        let ko = DiagnosticJourney(.export, "export", report: report, wants: wants, memory: { nil })
        ko.fail("export", NSError(domain: NSCocoaErrorDomain, code: 4)); guard ko.flush() else { return XCTFail("remise non finie à temps") }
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
        for flushed in journeys { guard flushed.flush() else { return XCTFail("remise non finie à temps") } }
        for e in sink.events {
            let line = DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0))
            for leak in ["Sentinelle", "/private", ".pdf"] { XCTAssertFalse(line.contains(leak), line) }
        }
        XCTAssertTrue(sink.events.contains { $0.cause == .from(NSError(domain: "autre", code: 9)) })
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
        noReceiver.fail("e", NSError(domain: NSCocoaErrorDomain, code: 1)); guard noReceiver.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(calls.get, 0, "sans récepteur : pas de mesure")
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        let info = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        info.succeed("e"); guard info.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(calls.get, 0, "hors mode : info non admise, pas de mesure")
        let error = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        error.fail("e", NSError(domain: NSCocoaErrorDomain, code: 1)); guard error.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(calls.get, 1); XCTAssertEqual(received.events.last?.memoryMB, 12)
        center.setDetailed(true)
        let manual = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: measure)
        manual.succeed("e"); guard manual.flush() else { return XCTFail("remise non finie à temps") }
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
        let entered = DispatchSemaphore(value: 0)
        let report: DiagnosticJourney.Report = { e, l in
            if e.outcome == .etape {   // retient la file : entrée signalée, puis attente du test
                entered.signal()
                released.set { $0 = hold.wait(timeout: .now() + 2) == .success }
            }
            center.emit(l, e)
        }
        let j = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: { calls.set { $0 += 1 }; return 5 })
        j.step("ecriture")
        guard entered.wait(timeout: .now() + 2) == .success else { hold.signal(); return XCTFail("étape jamais retenue") }
        XCTAssertTrue(j.succeed("e"), "issue réservée pendant que l'étape est retenue")
        center.setDetailed(false)
        hold.signal()
        guard j.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertTrue(released.get, "la file a bien été retenue puis relâchée par le test (pas par l'échéance)")
        XCTAssertEqual(calls.get, 0, "à la remise, l'info n'est plus admise : pas de mesure")
        XCTAssertFalse(received.events.contains { $0.outcome == .succes }, "et le centre ne l'écrit pas")
    }

    /// Provenance jusqu'au rendu : cause explicite, transfert, refus, `CustomNSError`.
    func testExplicitCausesCannotCarryAFreeDomain() {
        struct Custom: Error, CustomNSError { static var errorDomain: String { "Livre.Sentinelle" }; var errorCode: Int { 4 } }
        let sink = Sink()
        let explicit = DiagnosticCause.from(NSError(domain: "Livre.Sentinelle", code: 7))
        var js: [DiagnosticJourney] = []
        func make() -> DiagnosticJourney { let j = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { nil }); js.append(j); return j }
        make().fail("e", cause: explicit)
        make().refuse("e", cause: explicit)
        make().transfer(DiagnosticEvent(.erreur, .export, "export_notes_lecture", outcome: .repli, cause: explicit))
        make().fail("e", Custom())
        let parent = make(); let child = parent.child("f"); js.append(child)
        child.fail("f", cause: explicit); parent.fail("e", cause: explicit)
        for flushed in js { guard flushed.flush() else { return XCTFail("remise non finie à temps") } }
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
        guard j1.flush() else { return XCTFail("remise non finie à temps") }; guard j2.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(sink.events.filter { $0.outcome == .annule }.count, 2)
    }

    // MARK: E4 option A, A1 (AV-DIAG-011, conditions de l'inventaire `R2-CODEX-E4-A1-INVENTAIRE.md`)

    /// Types synthétiques **nommés** (identité visible au rendu : `DiagnosticKitTests.DiagnosticJourneyTests.X`).
    struct ClaimsCocoa: Error, CustomNSError { static var errorDomain: String { NSCocoaErrorDomain }; var errorCode: Int { 4 } }
    struct ClaimsCocoaCancel: Error, CustomNSError {
        static var errorDomain: String { NSCocoaErrorDomain }; var errorCode: Int { NSUserCancelledError }
    }
    struct ClaimsApp: Error, CustomNSError { static var errorDomain: String { "Kyokasho.Sentinelle" }; var errorCode: Int { 5 } }
    static let me = "DiagnosticKitTests.DiagnosticJourneyTests."

    /// Une erreur Swift qui **déclare** un domaine (système, préfixe approuvé, ou couple Cocoa « annulé ») garde l'identité
    /// de son type, et reste une panne ; un `NSError` libre à préfixe approuvé devient `autre` ; les vrais domaines système
    /// (classe `NSError`, types pont rangés comme `NSError`) restent.
    func testDeclaredDomainNeverReplacesTypeIdentity() {
        XCTAssertEqual(DiagnosticCause.from(ClaimsCocoa()).text, Self.me + "ClaimsCocoa#4")
        XCTAssertEqual(DiagnosticCause.from(ClaimsApp()).text, Self.me + "ClaimsApp#5")
        let declaredCancel = DiagnosticCause.from(ClaimsCocoaCancel())
        XCTAssertEqual(declaredCancel.text, Self.me + "ClaimsCocoaCancel#\(NSUserCancelledError)")
        XCTAssertFalse(declaredCancel.isCancellation, "couple Cocoa déclaré par un type Swift : pas une annulation")
        XCTAssertEqual(DiagnosticCause.from(NSError(domain: "Kyokasho.Sentinelle", code: 6)).text, "autre#6")
        XCTAssertEqual(DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: 4)).text, "NSCocoaErrorDomain#4")
        XCTAssertEqual(DiagnosticCause.from(CocoaError(.fileNoSuchFile)).text, "NSCocoaErrorDomain#4")
        XCTAssertEqual(DiagnosticCause.from(POSIXError(.ENOENT)).text, "NSPOSIXErrorDomain#2")
        XCTAssertEqual(DiagnosticCause.from(URLError(.timedOut)).text, "NSURLErrorDomain#\(URLError.timedOut.rawValue)")
        XCTAssertEqual(DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)), .annulee)
        let decoding = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "TitreSentinelle"))
        XCTAssertEqual(DiagnosticCause.from(decoding).text, "NSCocoaErrorDomain#4864", "type Foundation attesté (E3 inchangé)")
        let encoding = EncodingError.invalidValue(0, .init(codingPath: [], debugDescription: "TitreSentinelle"))
        XCTAssertEqual(DiagnosticCause.from(encoding).text, "NSCocoaErrorDomain#4866")
    }

    /// Valeur gardée = constante de la liste, lue une fois : une sous-classe dont `domain` change entre deux lectures ne
    /// fait pas passer son second texte.
    func testSystemDomainIsTheListConstantNotARereading() {
        final class Shifty: NSError, @unchecked Sendable {
            private let reads = NSLock(); private var n = 0
            override var domain: String { reads.withLock { n += 1; return n == 1 ? NSCocoaErrorDomain : "Kyokasho.Sentinelle" } }
        }
        let cause = DiagnosticCause.from(Shifty(domain: NSCocoaErrorDomain, code: 4))
        XCTAssertEqual(cause.text, "NSCocoaErrorDomain#4")
        guard case .systeme(let domain, _) = cause else { return XCTFail() }
        XCTAssertEqual(domain.raw, NSCocoaErrorDomain)
    }

    /// Annulation Swift, Cocoa et URL sous les trois formes : levée, cause explicite, repli **capté par la vraie fabrique**
    /// puis transféré → une issue `annule`, niveau `info`, sans cause, par `op`. Le couple Cocoa déclaré par un type Swift
    /// reste `erreur`. La ligne E3 du repli URL garde `cause=NSURLErrorDomain#-999`.
    func testCancellationOnEveryEntryAndDeclaredPairStaysError() {
        let sink = Sink()
        var cancelled: [DiagnosticJourney] = [], failed: [DiagnosticJourney] = []
        func make(_ list: inout [DiagnosticJourney]) -> DiagnosticJourney {
            let j = DiagnosticJourney(.export, "e", report: sink.report, wants: always, memory: { nil }); list.append(j); return j
        }
        let cocoaError = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        let thrown: [Error] = [CancellationError(), cocoaError, URLError(.cancelled)]
        // Cocoa « annulé » non canonique : un domaine Cocoa **réel** (extrait d'une erreur non annulée) recombiné avec le
        // numéro d'annulation par le cas public. `from` rend `.annulee` pour la vraie erreur ; la recombinaison doit
        // rester une annulation à toutes les entrées (revue R2 d'A1, passage 4).
        guard case .systeme(let cocoaDomain, _) = DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: 4)) else {
            return XCTFail("domaine Cocoa attendu")
        }
        let recombined = DiagnosticCause.systeme(domain: cocoaDomain, code: NSUserCancelledError)
        XCTAssertEqual(DiagnosticCause.from(cocoaError), .annulee)
        XCTAssertTrue(recombined.isCancellation)
        let explicit: [DiagnosticCause] = [.annulee, recombined, .from(URLError(.cancelled))]
        var recombinedCaptured = DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: CocoaError(.fileNoSuchFile), ref: nil)
        recombinedCaptured.cause = recombined
        XCTAssertTrue(make(&cancelled).transfer(recombinedCaptured))
        for error in thrown { XCTAssertTrue(make(&cancelled).fail("e", error)) }
        for cause in explicit { XCTAssertTrue(make(&cancelled).fail("e", cause: cause)) }
        for error in thrown {
            let captured = DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: error, ref: nil)
            XCTAssertTrue(make(&cancelled).transfer(captured))
        }
        XCTAssertTrue(make(&failed).fail("e", ClaimsCocoaCancel()))
        XCTAssertTrue(make(&failed).transfer(DiagnosticEvent.fallback("export_cartes_lecture", zone: .export,
                                                                      error: ClaimsCocoaCancel(), ref: nil)))
        for j in cancelled + failed { guard j.flush() else { return XCTFail("remise non finie à temps") } }
        let pairs = zip(sink.events, sink.levels)
        for j in cancelled {
            let ends = pairs.filter { $0.0.op == j.op && $0.0.outcome != .debut }
            XCTAssertEqual(ends.map(\.0.outcome), [.annule]); XCTAssertEqual(ends.map(\.1), [.info])
            XCTAssertEqual(ends.first?.0.cause, .aucune)
        }
        for j in failed {
            let ends = pairs.filter { $0.0.op == j.op && $0.0.outcome != .debut }
            XCTAssertEqual(ends.map(\.0.outcome), [.erreur]); XCTAssertEqual(ends.map(\.1), [.erreur])
            XCTAssertEqual(ends.first?.0.cause.text, Self.me + "ClaimsCocoaCancel#\(NSUserCancelledError)")
        }
        let urlFallback = DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: URLError(.cancelled), ref: nil)
        XCTAssertTrue(DiagnosticLine.event(urlFallback, at: Date(timeIntervalSince1970: 0)).contains("issue=repli cause=NSURLErrorDomain#-999"))
    }

    /// Filtre E3 réel (`DiagnosticOnceFilter.admit`) : deux domaines **qualifiés** libres de même numéro, même étape → le
    /// premier admis, le second supprimé ; un autre numéro admis.
    func testOnceFilterGroupsQualifiedFreeDomainsByCode() {
        let filter = DiagnosticOnceFilter()
        XCTAssertTrue(filter.admit("import_temporaire_attributs", .from(NSError(domain: "Kyokasho.Export", code: 3))))
        XCTAssertFalse(filter.admit("import_temporaire_attributs", .from(NSError(domain: "ReaderCore.Livre", code: 3))))
        XCTAssertTrue(filter.admit("import_temporaire_attributs", .from(NSError(domain: "Kyokasho.Export", code: 4))))
    }

    /// `flush` borné : une remise volontairement retenue le fait rendre `false` ; la barrière est ensuite libérée.
    func testFlushReturnsFalseWhileDeliveryIsHeld() {
        let hold = DispatchSemaphore(value: 0), entered = DispatchSemaphore(value: 0)
        let j = DiagnosticJourney(.export, "e", report: { e, _ in
            if e.outcome == .etape { entered.signal(); _ = hold.wait(timeout: .now() + 5) }
        }, wants: always, memory: { nil })
        j.step("x")
        guard entered.wait(timeout: .now() + 2) == .success else { hold.signal(); return XCTFail("étape jamais retenue") }
        XCTAssertFalse(j.flush(timeout: 0.2), "remise retenue : échéance atteinte")
        hold.signal()
        XCTAssertTrue(j.flush(), "barrière libérée : remise finie")
    }

    /// Fenêtre automatique, mode manuel **éteint**, horloge injectée : active, succès admis avec `mem` ; expirée, ni mesure
    /// supplémentaire ni issue reçue.
    func testMemoryFollowsAutomaticWindowWithInjectedClock() {
        let clock = Box(Date(timeIntervalSince1970: 1_000))
        let center = DiagnosticCenter(now: { clock.get })
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        center.setDetailed(false)
        center.setAutoDetail(.starting(at: clock.get))
        let calls = Box(0)
        let measure: @Sendable () -> Int? = { calls.set { $0 += 1 }; return 7 }
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        let active = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: measure)
        active.succeed("e"); guard active.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(calls.get, 1)
        XCTAssertEqual(received.events.filter { $0.op == active.op }.map(\.outcome), [.debut, .succes])
        XCTAssertEqual(received.events.last { $0.op == active.op }?.memoryMB, 7)
        clock.set { $0 = $0.addingTimeInterval(DiagnosticDetailWindow.duration + 1) }
        let expired = DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: measure)
        expired.succeed("e"); guard expired.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(calls.get, 1, "fenêtre expirée : pas de mesure")
        XCTAssertFalse(received.events.contains { $0.op == expired.op }, "ni issue reçue")
    }

    /// Bascule **après** la photographie (`wants` vrai, mesure faite) et juste **avant** le vrai `emit` (dans `report`) :
    /// le centre refuse avant le récepteur, sur le même `op`. Une mesure faite n'impose pas la remise.
    func testSwitchJustBeforeEmitIsRejectedAfterMeasurement() {
        let center = DiagnosticCenter()
        let received = Sink()
        _ = center.install(sink: { e in received.report(e, e.level) }, salt: 1)
        center.setDetailed(true)
        let calls = Box(0), admitted = Box<[Bool]>([]), reached = Box<[DiagnosticOperation?]>([])
        let wants: DiagnosticJourney.Wants = { level in
            let w = center.wants(level); if level == .info { admitted.set { $0.append(w) } }; return w
        }
        let report: DiagnosticJourney.Report = { e, l in
            if e.outcome == .succes { center.setDetailed(false); reached.set { $0.append(e.op) } }
            center.emit(l, e)
        }
        let j = DiagnosticJourney(.export, "e", report: report, wants: wants, memory: { calls.set { $0 += 1 }; return 9 })
        j.succeed("e"); guard j.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(admitted.get, [true], "photographie : admis")
        XCTAssertEqual(calls.get, 1, "mesure faite")
        XCTAssertEqual(reached.get, [j.op], "l'issue (avec mem) a atteint le vrai emit")
        XCTAssertEqual(received.events.filter { $0.op == j.op }.map(\.outcome), [.debut], "mais le centre l'a refusée")
    }

    /// De vraies erreurs jusqu'aux **octets** des fichiers partageables d'un magasin jetable : une ligne attendue par chemin
    /// et par `op` (et `parent`), causes attendues, chaque écriture réussie, aucune sentinelle (domaine, description, chemin).
    func testEveryPathWritesItsExpectedLineAndNoSentinel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("a1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DiagnosticStore(folder: folder)
        XCTAssertEqual(store.migrate(storedRevision: 0) { _ in }, .ready)
        let writes = Box<[Bool]>([])
        let center = DiagnosticCenter()
        // Récepteur sérialisé, comme celui de l'app (une file d'écriture) : chaque parcours remet depuis sa propre file.
        _ = center.install(sink: { e in
            writes.set { $0.append(store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0)) + "\n")) }
        }, salt: 1)
        center.setDetailed(true)   // le refus est une `info`
        let report: DiagnosticJourney.Report = { e, l in center.emit(l, e) }
        func make() -> DiagnosticJourney { DiagnosticJourney(.export, "e", report: report, wants: { center.wants($0) }, memory: { nil }) }
        let free = NSError(domain: "Kyokasho.Sentinelle", code: 6,
                           userInfo: [NSLocalizedDescriptionKey: "TitreSentinelle", NSFilePathErrorKey: "/private/Sentinelle.pdf"])
        let me = Self.me
        // (chemin, parcours, étape, issue, cause attendue)
        var expected: [(String, DiagnosticJourney, String, String, String)] = []
        let thrownType = make(); thrownType.fail("e", ClaimsApp()); expected.append(("levée, type", thrownType, "e", "erreur", me + "ClaimsApp#5"))
        let thrownCocoa = make(); thrownCocoa.fail("e", ClaimsCocoa()); expected.append(("levée, Cocoa déclaré", thrownCocoa, "e", "erreur", me + "ClaimsCocoa#4"))
        let thrownFree = make(); thrownFree.fail("e", free); expected.append(("levée, NSError libre", thrownFree, "e", "erreur", "autre#6"))
        let explicitFree = make(); explicitFree.fail("e", cause: .from(free)); expected.append(("explicite", explicitFree, "e", "erreur", "autre#6"))
        let refused = make(); refused.refuse("e", cause: .from(ClaimsApp())); expected.append(("refus", refused, "e", "refus", me + "ClaimsApp#5"))
        let transferred = make()
        XCTAssertTrue(transferred.transfer(DiagnosticEvent.fallback("export_notes_lecture", zone: .export, error: free, ref: nil)))
        expected.append(("repli transféré", transferred, "export_notes_lecture", "erreur", "autre#6"))
        let parent = make(); let child = parent.child("f")
        child.fail("f", ClaimsCocoa()); parent.fail("e", free)
        expected.append(("enfant", child, "f", "erreur", me + "ClaimsCocoa#4")); expected.append(("parent", parent, "e", "erreur", "autre#6"))
        center.emit(.erreur, DiagnosticEvent.fallback("export_cartes_lecture", zone: .export, error: free, ref: nil))   // repli conservé
        for (_, j, _, _, _) in expected { guard j.flush() else { return XCTFail("remise non finie à temps") } }
        XCTAssertFalse(writes.get.isEmpty); XCTAssertTrue(writes.get.allSatisfy { $0 }, "chaque écriture réussie")
        let bytes = try Data(contentsOf: store.journal)
        let lines = try XCTUnwrap(String(data: bytes, encoding: .utf8)).split(separator: "\n").map(String.init)
        for (path, j, step, outcome, cause) in expected {
            let mine = lines.filter { $0.contains("op=\(j.op.text) ") && !$0.contains("issue=debut") }
            XCTAssertEqual(mine.count, 1, "\(path) : une seule issue écrite")
            XCTAssertTrue(mine.first?.contains("étape=\(step) issue=\(outcome) cause=\(cause)") == true, "\(path) : \(mine)")
        }
        let childEnd = lines.filter { $0.contains("op=\(child.op.text) ") && !$0.contains("issue=debut") }
        XCTAssertEqual(childEnd.count, 1)
        XCTAssertTrue(childEnd.first?.contains("op=\(child.op.text) parent=\(parent.op.text) étape=f issue=erreur") == true,
                      "parent sur la ligne terminale de l'enfant : \(childEnd)")
        let kept = lines.filter { $0.contains("étape=export_cartes_lecture issue=repli") }
        guard kept.count == 1 else { return XCTFail("repli conservé : une ligne attendue, \(kept)") }
        XCTAssertFalse(kept[0].contains("op="), "repli conservé : sans op")
        XCTAssertTrue(kept[0].contains("cause=autre#6"))
        XCTAssertFalse(lines.contains { $0.contains("étape=export_notes_lecture issue=repli") }, "repli transféré : pas de doublon")
        for line in lines { XCTAssertFalse(line.contains("Sentinelle") || line.contains("/private"), line) }
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DiagnosticKit

/// PLAN-DIAG-001 E3 (AV-DIAG-003 AV3-01) : fabrique des replis et plafond par lancement.
final class DiagnosticFallbackTests: XCTestCase {
    func testFallbackFields() {
        let ref = DiagnosticCenter().ref("document-secret")
        let event = DiagnosticEvent.fallback("copies_liste", zone: .pages, error: NSError(domain: NSCocoaErrorDomain, code: 257),
                                             ref: ref)
        XCTAssertEqual(event.level, .erreur)
        XCTAssertEqual(event.zone, .pages)
        XCTAssertEqual(event.step.description, "copies_liste")
        XCTAssertEqual(event.outcome, .repli)
        XCTAssertEqual(event.cause, .from(NSError(domain: NSCocoaErrorDomain, code: 257)))
        XCTAssertEqual(event.ref, ref)
        XCTAssertNil(event.op)
        XCTAssertTrue(event.counts.isEmpty)
    }

    /// Ligne rendue avec des sentinelles : ni chemin, ni titre, ni identifiant brut.
    func testRenderedLineCarriesNoDataText() {
        let center = DiagnosticCenter()
        _ = center.install(sink: { _ in }, salt: 42)
        let error = NSError(domain: "/private/sentinelle/titre secret", code: 7,
                            userInfo: [NSLocalizedDescriptionKey: "/private/sentinelle/livre.pdf"])
        let line = DiagnosticLine.event(.fallback("journal_lecture", zone: .pages, error: error,
                                                  ref: center.ref("identifiant-sentinelle")), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(line.contains("[erreur] [pages]"), line)
        XCTAssertTrue(line.contains("étape=journal_lecture issue=repli cause=autre#7"), line)
        XCTAssertTrue(line.contains("doc="), line)
        for leak in ["sentinelle", "titre", "livre", "/private", "identifiant"] { XCTAssertFalse(line.contains(leak), line) }
    }

    func testFallbackWithoutRefWritesNoDoc() {
        let line = DiagnosticLine.event(.fallback("journal_illisible", zone: .pages,
                                                  error: NSError(domain: NSCocoaErrorDomain, code: 4864), ref: nil),
                                        at: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(line.contains("doc="), line)
    }

    func testOnceFilterOnePerStepAndCause() {
        let filter = DiagnosticOnceFilter()
        let a = DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: 256))
        let b = DiagnosticCause.from(NSError(domain: NSCocoaErrorDomain, code: 257))
        XCTAssertTrue(filter.admit("copies_liste", a))
        XCTAssertFalse(filter.admit("copies_liste", a), "même étape, même cause")
        XCTAssertTrue(filter.admit("copies_liste", b), "cause distincte")
        XCTAssertTrue(filter.admit("copie_fiche_lecture", a), "étape distincte")
        filter.reset()
        XCTAssertTrue(filter.admit("copies_liste", a), "état neuf : réémet")
    }

    func testOnceFilterIsBounded() {
        let filter = DiagnosticOnceFilter(capacity: 2)
        XCTAssertTrue(filter.admit("s", .from(NSError(domain: NSPOSIXErrorDomain, code: 1))))
        XCTAssertTrue(filter.admit("s", .from(NSError(domain: NSPOSIXErrorDomain, code: 2))))
        XCTAssertFalse(filter.admit("s", .from(NSError(domain: NSPOSIXErrorDomain, code: 3))), "borne atteinte : clé nouvelle refusée")
        XCTAssertEqual(filter.saturated, 1)
        XCTAssertFalse(filter.admit("s", .from(NSError(domain: NSPOSIXErrorDomain, code: 1))), "clé déjà vue toujours filtrée")
        XCTAssertEqual(filter.saturated, 1, "une clé déjà vue n'est pas comptée comme saturation")
        filter.reset()
        XCTAssertEqual(filter.saturated, 0)
        XCTAssertTrue(filter.admit("s", .from(NSError(domain: NSPOSIXErrorDomain, code: 3))))
    }

    func testOnceFilterIsAtomicAcrossThreads() {
        let filter = DiagnosticOnceFilter()
        let admitted = NSLock()
        var count = 0
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            if filter.admit("copies_liste", .lecture) { admitted.withLock { count += 1 } }
        }
        XCTAssertEqual(count, 1)
    }
}

/// `DiagnosticAttempt` (AV-DIAG-006 AV6-01) : opérations propres à iOS gardées dans l'app.
final class DiagnosticAttemptTests: XCTestCase {
    func testAttemptSuccessFailureCancellationAndCap() {
        var events: [DiagnosticEvent] = []
        var calls = 0
        XCTAssertTrue(DiagnosticAttempt.run("essai", zone: .dictionnaire, report: { events.append($0) }) { calls += 1 })
        XCTAssertTrue(events.isEmpty)
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 {
            XCTAssertFalse(DiagnosticAttempt.run("essai", zone: .dictionnaire, filter: filter, report: { events.append($0) }) {
                calls += 1; throw NSError(domain: NSCocoaErrorDomain, code: 1)
            })
        }
        XCTAssertEqual(calls, 3, "une tentative par passage")
        XCTAssertEqual(events.count, 1, "plafond")
        let e = events[0]
        XCTAssertEqual([e.step.description, e.zone.rawValue, e.outcome.rawValue, e.level.rawValue], ["essai", "dictionnaire", "repli", "erreur"])
        XCTAssertEqual(e.cause, .from(NSError(domain: NSCocoaErrorDomain, code: 1)))
        XCTAssertNil(e.ref); XCTAssertNil(e.op); XCTAssertNil(e.parent); XCTAssertNil(e.durationMs); XCTAssertNil(e.memoryMB)
        XCTAssertTrue(e.counts.isEmpty)
        events = []
        XCTAssertFalse(DiagnosticAttempt.run("essai", zone: .dictionnaire, report: { events.append($0) }) { throw CancellationError() })
        XCTAssertFalse(DiagnosticAttempt.run("essai", zone: .dictionnaire, report: { events.append($0) }) { throw URLError(.cancelled) })
        XCTAssertTrue(events.isEmpty, "annulations : silence à filtre vierge")
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
@testable import ReaderCore
import XCTest

/// E4 lot L9 (`E4-L9-CONTRAT.md` r4 § 6) : le **même** `ReaderOpeningJourney` et le **même** `ReaderEqualizationSummary`
/// que le lecteur, sur un vrai `DiagnosticJourney`. Les faits d'égalisation sont passés **bruts** (comme le rappel de
/// `equalizedDocument`), jamais un jalon déjà classé. L'ordonnancement est déterministe : chaque « retour du détaché » est
/// un appel explicite sur le `MainActor`, dans l'ordre voulu. Observations **par racine** (`op`). Non exécutés ici (PDFKit,
/// vue, `Task.detached` de l'app) : l'assistant d'égalisation réel et les raccords de `ReaderController`, gardés par
/// `tests/test_diagnostic_e4_l9_wiring.py` et `tests/test_diagnostic_e4_a4_guards.py`.
@MainActor
final class ReaderOpeningJourneyTests: XCTestCase {
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(DiagnosticEvent, DiagnosticLevel)] = []
        func add(_ e: DiagnosticEvent, _ l: DiagnosticLevel) { lock.withLock { stored.append((e, l)) } }
        var all: [(DiagnosticEvent, DiagnosticLevel)] { lock.withLock { stored } }
    }

    @MainActor final class Made { var all: [DiagnosticJourney] = [] }

    let sink = Sink()
    var roots: [DiagnosticJourney] = []
    /// État de la racine précédente **à l'entrée** de la fabrique (`nil` : aucune) : prouve l'ordre annulation → création.
    var closedAtMake: [Bool?] = []

    func makeTracker() -> ReaderOpeningJourney {
        let sink = self.sink
        return ReaderOpeningJourney(make: { [unowned self] in
            closedAtMake.append(roots.last?.isClosed)
            let j = DiagnosticJourney(.lecteur, "lecteur_ouverture", report: { e, l in sink.add(e, l) },
                                      wants: { _ in true }, now: { 0 }, memory: { nil })
            roots.append(j)
            return j
        })
    }

    /// Lignes d'une racine : `étape issue [compteurs] [cause]`, après avoir vidé sa file ; forme et niveau contrôlés.
    func lines(_ j: DiagnosticJourney, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        j.flush()
        XCTAssertEqual(j.extraFinishes, 0, "aucune fin en trop", file: file, line: line)
        return sink.all.filter { $0.0.op == j.op }.map { e, level in
            XCTAssertEqual(e.zone, .lecteur, file: file, line: line)
            XCTAssertNil(e.ref, "jamais de doc", file: file, line: line)
            XCTAssertNil(e.parent, file: file, line: line)
            XCTAssertEqual(level, e.outcome == .erreur ? .erreur : .info, file: file, line: line)
            var parts = ["\(e.step)", e.outcome.rawValue]
            parts += e.counts.map { "\($0.name)=\($0.value)" }
            if e.cause != .aucune { parts.append("cause=\(e.cause.text)") }
            return parts.joined(separator: " ")
        }
    }

    func summary(_ facts: [ReaderEqualizationFact]) -> ReaderEqualizationSummary {
        var s = ReaderEqualizationSummary()
        facts.forEach { s.record($0) }
        return s
    }

    /// Une ouverture complète adoptée avec ces faits : lignes de la racine.
    func adoptedLines(_ facts: [ReaderEqualizationFact], pages: Int = 3) -> [String] {
        let tracker = makeTracker()
        tracker.begin()
        let ticket = tracker.claim(generation: 1)!
        tracker.adopted(ticket, equalization: summary(facts), pages: pages)
        XCTAssertFalse(tracker.isPending)
        return lines(roots.last!)
    }

    // MARK: Table de l'égalisation (cas 01 à 10 de l'inventaire Codex), sur résultat adopté

    func testEqualizationTable() {
        let ok = "lecteur_ouverture succes pages=3"
        let cases: [([ReaderEqualizationFact], String)] = [
            ([.cacheAccepted], "egalisation_cache etape"),                                          // 01
            ([.emptyMarker], "egalisation_aucune etape"),                                           // 02
            ([.noPageScaled], "egalisation_aucune etape"),                                          // 03
            ([.preparedAccepted], "egalisation_preparee etape"),                                    // 04 et 10 (JSON ignoré)
            ([.cacheRejected, .preparedAccepted], "egalisation_regeneree etape"),                   // 05
            ([.cacheRejected, .noPageScaled], "egalisation_aucune etape cache_rejete=1"),           // 06
            ([.preparationFailed], "egalisation_repli etape"),                                      // 07
            ([.cacheRejected, .preparationFailed], "egalisation_repli etape cache_rejete=1"),       // 07 après rejet
            ([.scalingFailed, .scalingFailed, .noPageScaled], "egalisation_repli etape"),            // 08
            ([.cacheRejected, .scalingFailed, .noPageScaled], "egalisation_repli etape cache_rejete=1"),
            ([.scalingFailed, .preparedAccepted], "egalisation_preparee etape pages_non_egalisees=1"),   // 09
            ([.cacheRejected, .scalingFailed, .scalingFailed, .preparedAccepted],
             "egalisation_regeneree etape pages_non_egalisees=2"),
            ([.preparedAccepted, .cacheCleared], "egalisation_preparee etape recharge=1"),          // cache vidé
            ([.noPageScaled, .cacheCleared], "egalisation_aucune etape recharge=1"),
            ([.scalingFailed, .preparationFailed], "egalisation_repli etape"),                      // échec après partielle
        ]
        for (facts, milestone) in cases {
            XCTAssertEqual(adoptedLines(facts), ["lecteur_ouverture debut", milestone, ok], "\(facts)")
        }
    }

    func testMissingFactsGiveNoMilestone() {
        XCTAssertEqual(adoptedLines([]), ["lecteur_ouverture debut", "lecteur_ouverture succes pages=3"])
        XCTAssertEqual(adoptedLines([.cacheRejected]), ["lecteur_ouverture debut", "lecteur_ouverture succes pages=3"])
    }

    /// Cas 12 : `pages` est le compte présenté passé par l'appelant (une page coupée en deux compte deux).
    func testPagesIsPresentedCount() {
        XCTAssertEqual(adoptedLines([.emptyMarker], pages: 2).last, "lecteur_ouverture succes pages=2")
    }

    // MARK: Erreur de construction (cas 11)

    func testOwnerConstructionFailureIsTheOnlyLine() {
        let tracker = makeTracker()
        tracker.begin()
        let ticket = tracker.claim(generation: 4)!
        tracker.constructionFailed(ticket)
        tracker.adopted(ticket, equalization: summary([.preparedAccepted]), pages: 1)   // déjà conclu : muet
        XCTAssertEqual(lines(roots[0]), ["lecteur_ouverture debut", "lecteur_construction erreur cause=lecture"])
        XCTAssertFalse(tracker.isPending)
    }

    // MARK: Propriété (cas 13 à 15)

    func testNoOpeningBeforeLoadOrAfterOutcome() {
        let tracker = makeTracker()
        XCTAssertNil(tracker.claim(generation: 1), "rebuild avant load : hors L9")
        tracker.begin()
        let t = tracker.claim(generation: 2)!
        tracker.adopted(t, equalization: summary([.cacheAccepted]), pages: 1)
        XCTAssertNil(tracker.claim(generation: 3), "rebuild après succès : hors L9")
        tracker.begin()
        let e = tracker.claim(generation: 4)!
        tracker.constructionFailed(e)
        XCTAssertNil(tracker.claim(generation: 5), "rebuild après erreur : hors L9")
        XCTAssertEqual(roots.count, 2, "aucune racine créée par un rebuild")
        XCTAssertEqual(lines(roots[0]).count, 3)
        XCTAssertEqual(lines(roots[1]).count, 2)
    }

    /// Cas 14 : A retenu, B prend le titre ; A rendu avant puis après l'issue de B, sous toutes ses formes : B seul conclut.
    func testRebuildTransfersOwnershipAndOldGenerationIsSilent() {
        for bSucceeds in [true, false] {
            let tracker = makeTracker()
            tracker.begin()
            let a = tracker.claim(generation: 1)!
            let b = tracker.claim(generation: 2)!
            XCTAssertNotEqual(a, b)
            // A avant l'issue de B.
            tracker.adopted(a, equalization: summary([.preparedAccepted]), pages: 9)
            tracker.constructionFailed(a)
            tracker.abandoned(a)
            XCTAssertTrue(tracker.isPending)
            if bSucceeds { tracker.adopted(b, equalization: summary([.cacheAccepted]), pages: 4) }
            else { tracker.constructionFailed(b) }
            // A après l'issue de B.
            tracker.adopted(a, equalization: summary([.preparedAccepted]), pages: 9)
            tracker.constructionFailed(a)
            tracker.abandoned(a)
            let expected = bSucceeds
                ? ["lecteur_ouverture debut", "egalisation_cache etape", "lecteur_ouverture succes pages=4"]
                : ["lecteur_ouverture debut", "lecteur_construction erreur cause=lecture"]
            XCTAssertEqual(lines(roots.last!), expected)
        }
        XCTAssertEqual(roots.count, 2, "une racine par load, aucune par reconstruction")
    }

    /// Cas 15 : nouveau `load` pendant l'ouverture : l'ancienne finit `annule remplace=1` **avant** la création de la
    /// nouvelle ; son travail livré ensuite est muet.
    func testNewLoadReplacesPendingOpening() {
        let tracker = makeTracker()
        tracker.begin()
        let old = tracker.claim(generation: 1)!
        tracker.begin()
        XCTAssertEqual(closedAtMake, [nil, true], "annulation réservée avant l'appel de la fabrique")
        let new = tracker.claim(generation: 2)!
        tracker.adopted(old, equalization: summary([.cacheAccepted]), pages: 1)
        tracker.abandoned(old)
        tracker.adopted(new, equalization: summary([.cacheAccepted]), pages: 2)
        XCTAssertEqual(lines(roots[0]), ["lecteur_ouverture debut", "lecteur_ouverture annule remplace=1"])
        XCTAssertEqual(lines(roots[1]),
                       ["lecteur_ouverture debut", "egalisation_cache etape", "lecteur_ouverture succes pages=2"])
        // Un load après une ouverture conclue n'annule rien.
        tracker.begin()
        XCTAssertEqual(lines(roots[1]).count, 3)
        XCTAssertEqual(lines(roots[2]), ["lecteur_ouverture debut"])
    }

    /// `load` puis nouveau `load` avant toute construction (titre jamais attribué) : remplacement aussi.
    func testReplaceBeforeAnyClaim() {
        let tracker = makeTracker()
        tracker.begin()
        tracker.begin()
        XCTAssertEqual(lines(roots[0]), ["lecteur_ouverture debut", "lecteur_ouverture annule remplace=1"])
    }

    // MARK: Fermeture et secours (cas 16, 17)

    func testCloseConsumesPendingOpeningAndLateDeliveryIsSilent() {
        let tracker = makeTracker()
        tracker.begin()
        let t = tracker.claim(generation: 1)!
        tracker.close()
        XCTAssertTrue(roots[0].isClosed, "annule réservé avant le retour du détaché")
        XCTAssertFalse(tracker.isPending)
        tracker.adopted(t, equalization: summary([.preparedAccepted]), pages: 1)
        tracker.constructionFailed(t)
        tracker.abandoned(t)
        tracker.close()
        XCTAssertEqual(lines(roots[0]), ["lecteur_ouverture debut", "lecteur_ouverture annule"])
    }

    func testCloseAfterOutcomeOrWithoutOpeningAddsNothing() {
        let tracker = makeTracker()
        tracker.close()
        tracker.begin()
        tracker.adopted(tracker.claim(generation: 1)!, equalization: summary([]), pages: 1)
        tracker.close()
        XCTAssertEqual(lines(roots[0]), ["lecteur_ouverture debut", "lecteur_ouverture succes pages=1"])
    }

    /// Annulation propriétaire ou receveur perdu au retour (même entrée `abandoned`) : `annule`, aucun jalon ; puis les
    /// mêmes retours périmés sont muets.
    func testAbandonedOwnerCancelsAndStaleIsSilent() {
        let tracker = makeTracker()
        tracker.begin()
        let owner = tracker.claim(generation: 1)!
        tracker.abandoned(owner)
        tracker.abandoned(owner)
        XCTAssertEqual(lines(roots[0]), ["lecteur_ouverture debut", "lecteur_ouverture annule"])

        tracker.begin()
        let stale = tracker.claim(generation: 2)!
        let current = tracker.claim(generation: 3)!
        tracker.abandoned(stale)
        XCTAssertTrue(tracker.isPending, "un titre périmé ne conclut pas")
        tracker.abandoned(current)
        XCTAssertEqual(lines(roots[1]), ["lecteur_ouverture debut", "lecteur_ouverture annule"])
    }

    /// Le titre est lié à l'ouverture : une même génération d'une autre ouverture n'est pas propriétaire.
    func testTicketOfPreviousOpeningIsNotOwnerEvenWithSameGeneration() {
        let tracker = makeTracker()
        tracker.begin()
        let old = tracker.claim(generation: 7)!
        tracker.begin()
        _ = tracker.claim(generation: 7)
        tracker.adopted(old, equalization: summary([]), pages: 1)
        XCTAssertTrue(tracker.isPending)
        XCTAssertEqual(lines(roots[1]), ["lecteur_ouverture debut"])
    }

    // MARK: Admission et confidentialité, de bout en bout (R2 L9 constats 2 et 3b)

    /// Vrai `DiagnosticCenter` (vrai filtre de niveau) et vrai `DiagnosticStore` sur un dossier jetable, détail allumé puis
    /// éteint. Ouverture A adoptée (paire rejetée puis régénérée) avec le compte **produit** par `PresentationLayout` pour
    /// deux pages dont la seconde est découpée ; ouverture B en échec de construction. Relecture des octets du journal.
    /// Hors détail, l'erreur de B est le témoin positif reçu par le même journal ; les sentinelles (référence salée que
    /// porterait le document, champs `doc=`/`parent=`) sont cherchées dans des lignes dont la présence est d'abord établie.
    func testJournalThroughRealCenterAndStoreInBothModes() throws {
        let presented = PresentationLayout.pages(pageCount: 2, splitPages: [1], rightToLeft: false).count
        XCTAssertEqual(presented, 3, "une page découpée compte deux")
        for detailed in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("l9-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = DiagnosticStore(folder: folder)
            XCTAssertEqual(store.migrate(storedRevision: 0) { _ in }, .ready)
            let center = DiagnosticCenter()
            let lock = NSLock()
            _ = center.install(sink: { e in
                lock.withLock { XCTAssertTrue(store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0)) + "\n")) }
            }, salt: 7)
            center.setDetailed(detailed)
            let box = Made()
            let tracker = ReaderOpeningJourney(make: {
                let j = DiagnosticJourney(.lecteur, "lecteur_ouverture", report: { e, l in center.emit(l, e) },
                                          wants: { center.wants($0) }, memory: { nil })
                box.all.append(j)
                return j
            })
            tracker.begin()
            let a = tracker.claim(generation: 1)!
            tracker.adopted(a, equalization: summary([.cacheRejected, .preparedAccepted]), pages: presented)
            tracker.begin()
            tracker.constructionFailed(tracker.claim(generation: 2)!)
            let made = box.all
            XCTAssertEqual(made.count, 2)
            for j in made { XCTAssertTrue(j.flush(), "remise finie"); XCTAssertEqual(j.extraFinishes, 0) }

            let bytes = try Data(contentsOf: store.journal)
            let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
            let rows = text.split(separator: "\n").map(String.init)
            let decoded = rows.compactMap(ImportBatchTests.fields)
            XCTAssertEqual(decoded.count, rows.count, "aucune clé répétée")
            func key(_ d: [String: String]) -> String {
                d.filter { $0.key != "t" && $0.key != "mem" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                    .joined(separator: " ")
            }
            let (opA, opB) = (made[0].op.text, made[1].op.text)
            let error = ["op": opB, "étape": "lecteur_construction", "issue": "erreur", "cause": "lecture"]
            let expected: [[String: String]] = detailed ? [
                ["op": opA, "étape": "lecteur_ouverture", "issue": "debut"],
                ["op": opA, "étape": "egalisation_regeneree", "issue": "etape"],
                ["op": opA, "étape": "lecteur_ouverture", "issue": "succes", "pages": "\(presented)"],
                ["op": opB, "étape": "lecteur_ouverture", "issue": "debut"],
                error,
            ] : [error]
            XCTAssertEqual(decoded.map(key).sorted(), expected.map(key).sorted(), "détail \(detailed) :\n\(text)")
            XCTAssertTrue(rows.contains { $0.contains("[erreur]") && $0.contains("cause=lecture") }, "erreur admise")
            XCTAssertEqual(rows.contains { $0.contains("[info]") }, detailed, "info seulement en détail")
            let ref = center.ref("DocSecret-L9").text
            for sentinel in [ref, "doc=", "parent="] {
                XCTAssertFalse(text.contains(sentinel), "sentinelle « \(sentinel) » dans le journal")
            }
        }
    }

    // MARK: Forme (§ 5)

    func testFormattedLinesCarryNoDocumentData() {
        _ = adoptedLines([.cacheRejected, .scalingFailed, .preparedAccepted])
        roots.forEach { $0.flush() }
        let text = sink.all.map { DiagnosticLine.event($0.0, at: Date(timeIntervalSince1970: 0)) }
        XCTAssertEqual(text.count, 3)
        XCTAssertTrue(text.allSatisfy { $0.contains("[lecteur]") && !$0.contains("doc=") && !$0.contains("parent=") })
        XCTAssertTrue(text[1].contains("étape=egalisation_regeneree"))
        XCTAssertTrue(text[1].contains("pages_non_egalisees=1"))
    }
}

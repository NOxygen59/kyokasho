// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
@testable import ReaderCore
import XCTest

/// E4 lot L7 (`E4-L7-CONTRAT.md` § 5) : le **même** `LaunchJourney` que l'app (racine, reprise, décision), vrai
/// `DiagnosticJourney`, vrai centre relié à un vrai journal jetable ; lignes relues **sur le disque** avec oracles
/// littéraux. Réutilise le banc de `BackupJourneyTests` (journal, barrière, comparaison en multiplicité) ; horloge qui avance.
final class LaunchJourneyTests: XCTestCase {
    var bench: BackupJourneyTests!

    override func setUpWithError() throws {
        bench = BackupJourneyTests()
        try bench.setUpWithError()
        LaunchJourney.resetForTests()
    }

    override func tearDown() {
        LaunchJourney.resetForTests()
        bench.tearDown()
    }

    typealias Line = ExportPreflightTests.Line

    /// Horloge contrôlée (nanosecondes) : avance à la main pour prouver d'où part la durée.
    final class Clock: @unchecked Sendable {
        private let lock = NSLock(); private var value: UInt64 = 0
        func read() -> UInt64 { lock.withLock { value } }
        func advance(ms: UInt64) { lock.withLock { value += ms * 1_000_000 } }
    }
    let clock = Clock()
    /// Chaque objet construit par la fabrique, pour vérifier le nombre d'appels, l'identité et vider toutes les files.
    var built: [DiagnosticJourney] = []

    var make: LaunchJourney.Make {
        let center = bench.center!, clock = self.clock
        return { [unowned self] in
            let j = DiagnosticJourney(.app, "lancement", report: { e, l in center.emit(l, e) }, wants: { center.wants($0) },
                                      now: { clock.read() }, memory: { nil })
            built.append(j)
            return j
        }
    }

    /// Ligne d'une racine L7 : zone `app`, **jamais** de `parent` ni de `doc`, `t` seulement sur l'issue.
    func line(_ j: DiagnosticJourney, _ step: String, _ issue: String, level: String = "info", cause: String? = nil,
              counts: [String: String] = [:], t: String = "0ms") -> Line {
        XCTAssertNil(j.parent, "une racine du lancement n'a pas de parent")
        var f = ["op": j.op.text, "étape": step, "issue": issue]
        f["cause"] = cause
        if !["debut", "etape"].contains(issue) { f["t"] = t }
        f.merge(counts) { a, _ in a }
        return Line(level: level, zone: "app", fields: f)
    }

    /// Relit le journal en vidant d'abord les files de **tous** les objets construits (pas seulement ceux rendus).
    func assertJournal(_ expected: [Line], file: StaticString = #filePath, line: UInt = #line) throws {
        try bench.assertJournal(built, expected, file: file, line: line)
    }

    func state(blocked: Bool = false, database: Error? = nil, review: Bool = false, dictionary: Bool = false,
               settings: Bool = false) -> LaunchJourney.State {
        .init(restoreBlocked: blocked, databaseError: database, reviewFailed: review, dictionaryFailed: dictionary,
              settingsFailed: settings)
    }

    /// Erreur de base avec textes sentinelles (jamais écrits).
    let databaseFailure = NSError(domain: NSCocoaErrorDomain, code: 256,
                                  userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete", NSFilePathErrorKey: "/CheminSecret/NomSecret.sqlite"])
    /// Refus fabriqué par `AppModel.init` quand la restauration est bloquée.
    let restoreRefusal = NSError(domain: "Kyokasho.Backup", code: 2, userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete NomSecret"])

    // MARK: - Racine

    func testBeginIsTakenOnceByIdentityAndTimedFromBegin() throws {
        LaunchJourney.begin(make: make)
        XCTAssertEqual(built.count, 1)
        clock.advance(ms: 42)
        LaunchJourney.begin(make: make) // déjà réclamé : sans effet
        let j = try XCTUnwrap(LaunchJourney.take(make: make))
        XCTAssertTrue(j === built[0], "la racine reprise est celle de begin")
        XCTAssertNil(LaunchJourney.take(make: make), "après reprise : plus aucune racine")
        LaunchJourney.begin(make: make)
        XCTAssertNil(LaunchJourney.take(make: make))
        XCTAssertEqual(built.count, 1, "un seul objet construit par processus")
        LaunchJourney.finish(j, state())
        LaunchJourney.finish(nil, state()) // sans racine : rien
        try assertJournal([line(j, "lancement", "debut"), line(j, "lancement", "succes", t: "42ms")])
    }

    func testTakeWithoutBeginClaimsOnce() throws {
        let j = try XCTUnwrap(LaunchJourney.take(make: make))
        XCTAssertTrue(j === built[0])
        LaunchJourney.begin(make: make)
        XCTAssertNil(LaunchJourney.take(make: make))
        XCTAssertEqual(built.count, 1)
        LaunchJourney.finish(j, state())
        try assertJournal([line(j, "lancement", "debut"), line(j, "lancement", "succes")])
    }

    // MARK: - Décision

    func testNominalSuccessHasNoCounts() throws {
        let j = make()
        LaunchJourney.finish(j, state())
        try assertJournal([line(j, "lancement", "debut"), line(j, "lancement", "succes")])
    }

    func testSecondaryFailuresAreCountedOnSuccessOnlyWhenTrue() throws {
        let a = make(), d = make(), r = make(), b = make(), c = make()
        LaunchJourney.finish(a, state(review: true))
        LaunchJourney.finish(d, state(dictionary: true))
        LaunchJourney.finish(r, state(settings: true))
        LaunchJourney.finish(b, state(dictionary: true, settings: true))
        LaunchJourney.finish(c, state(review: true, dictionary: true, settings: true))
        try assertJournal([
            line(a, "lancement", "debut"), line(a, "lancement", "succes", counts: ["cartes_hs": "1"]),
            line(d, "lancement", "debut"), line(d, "lancement", "succes", counts: ["dictionnaires_hs": "1"]),
            line(r, "lancement", "debut"), line(r, "lancement", "succes", counts: ["reglages_hs": "1"]),
            line(b, "lancement", "debut"), line(b, "lancement", "succes", counts: ["dictionnaires_hs": "1", "reglages_hs": "1"]),
            line(c, "lancement", "debut"),
            line(c, "lancement", "succes", counts: ["cartes_hs": "1", "dictionnaires_hs": "1", "reglages_hs": "1"]),
        ])
    }

    func testDatabaseFailureIsAnErrorWithReducedCause() throws {
        let j = make()
        LaunchJourney.finish(j, state(database: databaseFailure, review: true, dictionary: true, settings: true))
        try assertJournal([line(j, "lancement", "debut"),
                                      line(j, "lancement_base", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#256")])
    }

    func testBlockedRestoreIsOneRefusalWithoutCauseNorDatabaseError() throws {
        let j = make()
        LaunchJourney.finish(j, state(blocked: true, database: restoreRefusal, review: true, dictionary: true, settings: true))
        try assertJournal([line(j, "lancement", "debut"), line(j, "lancement_restauration_bloquee", "refus")])
    }

    func testSecondFinishIsIgnoredCountedAndNotWritten() throws {
        let j = make()
        LaunchJourney.finish(j, state())
        LaunchJourney.finish(j, state(database: databaseFailure))
        XCTAssertTrue(j.flush())
        XCTAssertEqual(j.extraFinishes, 1)
        built = [] // le banc refuse les fins en trop : octets relus seuls
        try assertJournal([line(j, "lancement", "debut"), line(j, "lancement", "succes")])
    }

    func testAttestedCancellationOfTheDatabaseIsCancelWithoutCause() throws {
        let j = make()
        LaunchJourney.finish(j, state(database: CancellationError()))
        try assertJournal([line(j, "lancement", "debut"), line(j, "lancement_base", "annule")])
    }

    /// Mode normal (non détaillé) : `debut`, `succes` et `refus` sont `info`, donc absents ; l'erreur de base reste.
    func testNormalModeKeepsOnlyTheDatabaseError() throws {
        bench.center.setDetailed(false)
        let ok = make(), refused = make(), failed = make()
        LaunchJourney.finish(ok, state(review: true))
        LaunchJourney.finish(refused, state(blocked: true))
        LaunchJourney.finish(failed, state(database: databaseFailure))
        try assertJournal([
            line(failed, "lancement_base", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#256"),
        ])
    }
}

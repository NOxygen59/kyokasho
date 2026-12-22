// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
@testable import GLMOCRKit
@testable import OCRKit
import XCTest

/// E4 lot L11 (`E4-L11-CONTRAT.md` § 6) : le **vrai** `ModelSlot` (celui de `GLMModel`), sans MLX. Conteneur factice,
/// chargeur à portes par appel, porte de reprise du créateur, effets enregistrés, récepteur enregistreur. Synchronisé
/// sur l'état (portes, compteurs), jamais sur un délai.
final class ModelSlotTests: XCTestCase {
    // MARK: - Factices

    final class Box: Sendable { let id: Int; init(_ id: Int) { self.id = id } }

    /// Porte : retient chaque arrivant jusqu'à `open()`.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var opened = false, arrived = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []
        var arrivals: Int { lock.withLock { arrived } }
        func wait() async {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let now: Bool = lock.withLock {
                    arrived += 1
                    if opened { return true }
                    waiters.append(c)
                    return false
                }
                if now { c.resume() }
            }
        }
        func open() {
            let all: [CheckedContinuation<Void, Never>] = lock.withLock { opened = true; defer { waiters = [] }; return waiters }
            all.forEach { $0.resume() }
        }
    }

    /// Chargeur : appel n° k retenu par `gate(k)`, puis rend `Box(k)` ou lève `failures[k]`. Ignore l'annulation.
    final class Loader: @unchecked Sendable {
        private let lock = NSLock()
        private var gates: [Int: Gate] = [:]
        private var urls: [URL] = []
        private var failures: [Int: Error] = [:]
        private var spare = Int.max
        private var hook: (@Sendable () async -> Void)?
        /// Témoin du harnais : appelé après la décision de retenir un chargement, avant son attente.
        func pauseAfterDecision(_ h: @escaping @Sendable () async -> Void) { lock.withLock { hook = h } }
        var calls: [URL] { lock.withLock { urls } }
        func gate(_ k: Int) -> Gate { lock.withLock { gateLocked(k) } }
        /// Sous le verrou : porte n° k, créée **ouverte** si le nettoyage est passé (`spare == 0`).
        private func gateLocked(_ k: Int) -> Gate {
            if let g = gates[k] { return g }
            let g = Gate(); gates[k] = g
            if k >= spare { g.open() }
            return g
        }
        /// Chargements inattendus (n° ≥ `k`) rendus tout de suite : un mutant fait échouer l'assertion visée, pas un blocage.
        func spareFrom(_ k: Int) { lock.withLock { spare = k } }
        /// Fin de test : tout chargement retenu ou à venir est relâché.
        func releaseAll() { let all: [Gate] = lock.withLock { spare = 0; return Array(gates.values) }; all.forEach { $0.open() } }
        func fail(_ k: Int, with error: Error) { lock.withLock { failures[k] = error } }
        func load(_ url: URL, _: Set<String>) async throws -> Box {
            // Décision et porte prises sous le même verrou que `releaseAll` : pas de porte fermée créée après le nettoyage.
            let (k, held): (Int, Gate?) = lock.withLock {
                urls.append(url)
                let k = urls.count - 1
                return (k, k >= spare ? nil : gateLocked(k))
            }
            if held != nil, let hook = lock.withLock({ hook }) { await hook() }
            if let held { await held.wait() }
            if let error = lock.withLock({ failures[k] }) { throw error }
            return Box(k)
        }
    }

    /// Effets MLX enregistrés et événements remis.
    final class Record: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [String] = []
        private var delivered: [DiagnosticEvent] = []
        private var made: [ModelLoadJourney] = []
        private var freed: [DiagnosticJourney] = []
        func released(_ j: DiagnosticJourney) { lock.withLock { freed.append(j) } }
        var releaseJournals: [DiagnosticJourney] { lock.withLock { freed } }
        func note(_ s: String) { lock.withLock { log.append(s) } }
        var effects: [String] { lock.withLock { log } }
        func count(_ s: String) -> Int { effects.filter { $0 == s }.count }
        func add(_ e: DiagnosticEvent) { lock.withLock { delivered.append(e) } }
        var events: [DiagnosticEvent] { lock.withLock { delivered } }
        func created(_ j: ModelLoadJourney) { lock.withLock { made.append(j) } }
        var journals: [ModelLoadJourney] { lock.withLock { made } }
        func events(_ op: DiagnosticOperation) -> [DiagnosticEvent] { events.filter { $0.op == op } }
        func releases() -> [DiagnosticEvent] { events.filter { "\($0.step)" == "mlx_liberation" || $0.outcome == .etape && ["changement", "inactivite", "demande"].contains("\($0.step)") } }
    }

    let A = URL(fileURLWithPath: "/tmp/DossierSecret-A")
    let B = URL(fileURLWithPath: "/tmp/DossierSecret-B")

    /// Sommeils du minuteur : appel n° k retenu par `gate(k)`.
    final class Sleeps: @unchecked Sendable {
        private let lock = NSLock()
        private var gates: [Int: Gate] = [:], calls = 0
        func gate(_ k: Int) -> Gate {
            let (g, open): (Gate, Bool) = lock.withLock { if let g = gates[k] { return (g, done) }; let g = Gate(); gates[k] = g; return (g, done) }
            if open { g.open() }
            return g
        }
        func sleep() async { let k: Int = lock.withLock { calls += 1; return calls - 1 }; await gate(k).wait() }
        func releaseAll() { let all: [Gate] = lock.withLock { done = true; return Array(gates.values) }; all.forEach { $0.open() } }
        private var done = false
    }

    /// Portes relâchées à la fin de chaque test, même après un échec ou une sortie anticipée.
    private var cleanups: [() -> Void] = []
    override func tearDown() { cleanups.forEach { $0() }; cleanups = []; super.tearDown() }

    func makeSlot(_ loader: Loader, _ rec: Record, sleep: Gate = Gate(), resume: Gate? = nil, sleeps: Sleeps? = nil) -> ModelSlot<Box> {
        cleanups.append { loader.releaseAll(); sleep.open(); resume?.open(); sleeps?.releaseAll() }
        return ModelSlot<Box>(effects: .init(
            load: { try await loader.load($0, $1) },
            prepare: { rec.note("cacheLimit") },
            clearCache: { rec.note("clearCache") },
            idleSleep: { rec.note("sleep"); if let sleeps { await sleeps.sleep() } else { await sleep.wait() } },
            gpu: { rec.note("gpu"); return (7, 3) },
            sink: .init(report: { e, _ in rec.add(e) }, wants: { _ in true }, created: { rec.created($0) },
                         released: { rec.released($0) }),
            resumeGate: resume.map { g in { await g.wait() } }))
    }

    /// Attend une condition d'état (bornée à 5 s) ; un délai dépassé échoue nommé **et arrête** le scénario.
    func until(_ what: String, _ cond: () async -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while !(await cond()) {
            if Date() > end { XCTFail("délai dépassé : \(what)"); throw Blocked() }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    struct Blocked: Error {}

    /// Une seule reprise de la continuation (le premier de la tâche ou du délai).
    final class Once<T>: @unchecked Sendable {
        let lock = NSLock(); var c: CheckedContinuation<Result<T, Error>?, Never>?
        init(_ c: CheckedContinuation<Result<T, Error>?, Never>) { self.c = c }
        func resume(_ r: Result<T, Error>?) { lock.withLock { defer { c = nil }; return c }?.resume(returning: r) }
    }

    /// Résultat d'une tâche, borné à 5 s : un blocage échoue nommé au lieu d'arrêter la suite.
    func settle<T: Sendable>(_ task: Task<T, Error>, _ what: String) async throws -> T {
        let result: Result<T, Error>? = await withCheckedContinuation { c in
            let once = Once(c)
            Task { once.resume(await task.result) }
            Task { try? await Task.sleep(nanoseconds: 5_000_000_000); once.resume(nil) }
        }
        guard let result else { XCTFail("blocage : \(what)"); throw Blocked() }
        return try result.get()
    }

    func settle(_ task: Task<Void, Never>?, _ what: String) async throws {
        guard let task else { return }
        try await settle(Task<Void, Error> { await task.value }, what)
    }

    func acquire(_ slot: ModelSlot<Box>, _ dir: URL, _ what: String) async throws -> Box {
        try await settle(Task { try await slot.acquire(directory: dir, extraEOSTokens: []) }, what)
    }

    /// Chaque objet créé, dans l'ordre de création : issue réservée, aucune issue ou étape en trop, suite remise exacte.
    func assertJournals(_ rec: Record, _ expected: [[String]], file: StaticString = #filePath, line: UInt = #line) async throws {
        let journals = rec.journals
        XCTAssertEqual(journals.count, expected.count, "objets créés", file: file, line: line)
        for (j, want) in zip(journals, expected) {
            XCTAssertTrue(j.isClosed, "issue réservée", file: file, line: line)
            XCTAssertEqual(j.extraFinishes, 0, "extraFinishes", file: file, line: line)
            let got = try await trail(rec, j.op)
            XCTAssertEqual(got, want, file: file, line: line)
        }
    }

    /// Chaque libération, dans l'ordre de création : issue réservée, aucune issue ou étape en trop, suite exacte.
    func assertReleases(_ rec: Record, _ motives: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        let journeys = rec.releaseJournals
        XCTAssertEqual(journeys.count, motives.count, "libérations créées", file: file, line: line)
        for (j, motive) in zip(journeys, motives) {
            XCTAssertTrue(j.isClosed, "libération réservée", file: file, line: line)
            XCTAssertEqual(j.extraFinishes, 0, "libération : extraFinishes", file: file, line: line)
            let got = try await trail(rec, j.op)
            XCTAssertEqual(got, ["debut mlx_liberation", "etape \(motive)", "succes mlx_liberation"], file: file, line: line)
        }
    }

    /// Suite des événements remis pour l'objet, attendue jusqu'à son issue.
    func trail(_ rec: Record, _ op: DiagnosticOperation) async throws -> [String] {
        try await until("issue remise") { rec.events(op).contains { ![.debut, .etape].contains($0.outcome) } }
        return rec.events(op).map { e in
            ([e.outcome.rawValue, "\(e.step)"] + (e.cause == .aucune ? [] : ["cause=\(e.cause.text)"])
             + e.counts.map { "\($0.name)=\($0.value)" }).joined(separator: " ")
        }
    }

    /// Motifs des libérations remises, une fois `k` issues remises.
    func releaseSteps(_ rec: Record, _ k: Int) async throws -> [String] {
        try await until("\(k) libérations remises") { rec.releases().filter { $0.outcome == .succes }.count == k }
        return rec.releases().filter { $0.outcome == .etape }.map { "\($0.step)" }.sorted()
    }

    // MARK: - Traduction d'un mot (UX-C)

    /// Un autre modèle travaille ou se charge : refus, sans l'annuler ni le remplacer. Libre ou identique : accepté.
    func testWordNeverReplacesAWorkingModel() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        let reading = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("chargement parti") { loader.calls.count == 1 }
        for state in ["pendant le chargement", "pendant la lecture"] {
            do { _ = try await slot.acquireIfFree(directory: B); XCTFail("B accepté \(state)") } catch { XCTAssertTrue(error is LocalAINotReady, state) }
            loader.gate(0).open()
            let read = try await settle(reading, "lecture")
            XCTAssertEqual(read.id, 0, state)
        }
        XCTAssertEqual(loader.calls, [A], "le refus ne charge rien")
        let shared = try await slot.acquireIfFree(directory: A)
        XCTAssertEqual(shared.id, 0, "même modèle : partagé")
        await slot.release(); await slot.release()
        loader.spareFrom(1)
        let word = try await slot.acquireIfFree(directory: B)
        XCTAssertEqual(word.id, 1, "modèle gardé mais inactif : remplacé")
        await slot.release()
    }

    // MARK: - Cache

    func testCacheHitCreatesNothing() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(0)
        let first = try await acquire(slot, A, "premier")
        let second = try await acquire(slot, A, "second (cache)")
        XCTAssertTrue(first === second, "même conteneur")
        XCTAssertEqual(loader.calls, [A], "chargeur non rappelé")
        try await assertJournals(rec, [["debut mlx_chargement", "succes mlx_chargement attentes=0"]])
    }

    // MARK: - Rejoints

    func testJoinerWokenBeforeCreatorDoesNotConclude() async throws {
        let loader = Loader(), rec = Record(), resume = Gate()
        let slot = makeSlot(loader, rec, resume: resume)
        loader.spareFrom(1)
        let creator = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("chargeur appelé") { loader.calls.count == 1 }
        let joiners = (0..<3).map { _ in Task { try await slot.acquire(directory: A, extraEOSTokens: []) } }
        let journal = try XCTUnwrap(rec.journals.first, "journal du créateur")
        try await until("trois rejoints comptés") { journal.waitsForTests == 3 }
        loader.gate(0).open()
        try await until("créateur retenu à la reprise") { resume.arrivals == 1 }
        var got: [Box] = []
        for joiner in joiners { got.append(try await settle(joiner, "rejoint")) }
        // Les rejoints ont rendu, l'issue de l'objet n'est pas réservée : ils ne concluent pas.
        XCTAssertFalse(journal.isClosed, "issue non réservée quand les rejoints rendent")
        resume.open()
        let mine = try await settle(creator, "créateur")
        XCTAssertTrue(got.allSatisfy { $0 === mine })
        XCTAssertEqual(loader.calls, [A])
        try await assertJournals(rec, [["debut mlx_chargement", "etape attente", "succes mlx_chargement attentes=3"]])
    }

    // MARK: - Abandons

    func testReplacedTasksReturnInReverseOrder() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(3)
        let a1 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A1 lancé") { loader.calls.count == 1 }
        let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
        try await until("B lancé") { loader.calls.count == 2 }
        let a2 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A2 lancé") { loader.calls.count == 3 }
        loader.gate(2).open()
        let a2Box = try await settle(a2, "A2")
        loader.gate(1).open()
        let bBox = try await settle(b, "B")
        loader.gate(0).open()
        let a1Box = try await settle(a1, "A1")
        // Résultats rendus inchangés : chacun reçoit le conteneur de sa tâche.
        XCTAssertEqual([a1Box.id, bBox.id, a2Box.id], [0, 1, 2])
        try await assertJournals(rec, [
            ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"],
            ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"],
            ["debut mlx_chargement", "succes mlx_chargement attentes=0"],
        ])
        // L'ancien A1 n'est pas remis dans `loaded` : A2 est gardé (nouvel appel = cache, pas de chargement).
        let again = try await acquire(slot, A, "A (cache)")
        XCTAssertTrue(again === a2Box, "A2 gardé, pas l'ancien A1")
        XCTAssertEqual(loader.calls.count, 3)
        XCTAssertEqual(rec.releases().count, 0)
        try await assertReleases(rec, [])
    }

    func testUnloadTargetsLoadingTaskThatStillReturns() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(2)
        let a = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A lancé") { loader.calls.count == 1 }
        await slot.unload(directory: A)
        let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
        try await until("B lancé") { loader.calls.count == 2 }
        loader.gate(0).open()
        let aBox = try await settle(a, "A")
        XCTAssertEqual(aBox.id, 0, "conteneur rendu à l'appelant malgré l'abandon")
        loader.gate(1).open()
        _ = try await settle(b, "B")
        // Motif fixé au premier abandon (`libere`), jamais réécrit par la demande de B.
        try await assertJournals(rec, [
            ["debut mlx_chargement", "annule mlx_chargement libere=1 attentes=0"],
            ["debut mlx_chargement", "succes mlx_chargement attentes=0"],
        ])
        let status = await slot.status()
        XCTAssertEqual(status.loaded, B)
        XCTAssertEqual(rec.releases().count, 0)   // `unload` sans modèle gardé : pas de ligne…
        try await assertReleases(rec, [])
        XCTAssertEqual(rec.effects.prefix(3), ["cacheLimit", "clearCache", "cacheLimit"])   // … mais son `clearCache`.
    }

    func testReplacedTaskThatFailsKeepsMotiveAndNewEntry() async throws {
        for failure in [NSError(domain: NSCocoaErrorDomain, code: 4) as Error, CancellationError()] {
            let loader = Loader(), rec = Record()
            let slot = makeSlot(loader, rec)
            loader.spareFrom(2)
            loader.fail(0, with: failure)
            let a = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
            try await until("A lancé") { loader.calls.count == 1 }
            let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
            try await until("B lancé") { loader.calls.count == 2 }
            loader.gate(0).open()
            do { _ = try await settle(a, "A"); XCTFail("A doit lever") } catch {
                if error is Blocked { throw error }
                // Erreur rendue inchangée.
                XCTAssertEqual((error as NSError).domain, (failure as NSError).domain)
                XCTAssertEqual((error as NSError).code, (failure as NSError).code)
            }
            // L'échec de l'ancienne tâche n'efface pas l'entrée de la nouvelle (génération).
            let loading = await slot.status().loading
            XCTAssertEqual(loading, B, "entrée de B gardée")
            loader.gate(1).open()
            _ = try await settle(b, "B")
            try await assertJournals(rec, [
                ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"],
                ["debut mlx_chargement", "succes mlx_chargement attentes=0"],
            ])
        }
    }

    /// A1 → B → A2 : l'échec de A1 (même dossier que A2) n'efface pas l'entrée de A2 (génération, pas URL).
    func testFailureOfOldTaskKeepsSameDirectoryEntry() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(3)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        let a1 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A1 lancé") { loader.calls.count == 1 }
        let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
        try await until("B lancé") { loader.calls.count == 2 }
        let a2 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A2 lancé") { loader.calls.count == 3 }
        loader.gate(0).open()
        do { _ = try await settle(a1, "A1"); XCTFail("A1 doit lever") } catch { if error is Blocked { throw error }; XCTAssertEqual((error as NSError).code, 4) }
        let loading = await slot.status().loading
        XCTAssertEqual(loading, A, "entrée de A2 gardée")
        // Un nouvel appel pour A rejoint A2 (pas de quatrième chargement).
        let joiner = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("rejoint de A2 compté") { rec.journals.count == 3 && rec.journals[2].waitsForTests == 1 }
        loader.gate(1).open(); loader.gate(2).open()
        _ = try await settle(b, "B")
        let mine = try await settle(a2, "A2"), joined = try await settle(joiner, "rejoint")
        XCTAssertTrue(mine === joined)
        XCTAssertEqual(loader.calls.count, 3, "pas de quatrième chargement")
        try await assertJournals(rec, [
            ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"],
            ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"],
            ["debut mlx_chargement", "etape attente", "succes mlx_chargement attentes=1"],
        ])
    }

    // MARK: - Échecs et § 5

    /// Rejoint réveillé avant le créateur sur le chemin d'erreur (porte de reprise), puis appel suivant (§ 5).
    func testFailureWithJoinerThenNewTask() async throws {
        let loader = Loader(), rec = Record(), resume = Gate()
        let slot = makeSlot(loader, rec, resume: resume)
        loader.spareFrom(2)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        let creator = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A lancé") { loader.calls.count == 1 }
        let joiner = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        let journal = try XCTUnwrap(rec.journals.first, "journal du créateur")
        try await until("rejoint compté") { journal.waitsForTests == 1 }
        loader.gate(0).open()
        try await until("créateur retenu à la reprise") { resume.arrivals == 1 }
        do { _ = try await settle(joiner, "rejoint"); XCTFail("le rejoint doit lever") } catch {
            if error is Blocked { throw error }
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
            XCTAssertEqual((error as NSError).code, 4)
        }
        XCTAssertFalse(journal.isClosed, "issue non réservée quand le rejoint lève")
        let during = await slot.status().loading
        XCTAssertEqual(during, A, "entrée encore là tant que le créateur n'a pas repris")
        resume.open()
        do { _ = try await settle(creator, "créateur"); XCTFail("le créateur doit lever") } catch {
            if error is Blocked { throw error }
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
            XCTAssertEqual((error as NSError).code, 4)
        }
        let status = await slot.status()
        XCTAssertNil(status.loading, "§ 5 : plus « en chargement… »")
        XCTAssertNil(status.loaded)
        // Appel suivant : nouvelle tâche, nouveau chargement, nouvel objet.
        loader.gate(1).open()
        let box = try await acquire(slot, A, "appel suivant")
        XCTAssertEqual(box.id, 1)
        XCTAssertEqual(loader.calls, [A, A])
        try await assertJournals(rec, [
            ["debut mlx_chargement", "etape attente", "erreur mlx_chargement cause=NSCocoaErrorDomain#4 attentes=1"],
            ["debut mlx_chargement", "succes mlx_chargement attentes=0"],
        ])
    }

    func testAttestedCancellationWithoutAbandon() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(0)
        loader.fail(0, with: CancellationError())
        do { _ = try await acquire(slot, A, "A"); XCTFail("doit lever") } catch {
            if error is Blocked { throw error }
            XCTAssertTrue(error is CancellationError)
        }
        try await assertJournals(rec, [["debut mlx_chargement", "annule mlx_chargement attentes=0"]])
    }

    func testRealFailureOnCancelledCallerIsAnError() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(1)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        let caller = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        try await until("A lancé") { loader.calls.count == 1 }
        caller.cancel()
        loader.gate(0).open()
        do { _ = try await settle(caller, "appelant"); XCTFail("doit lever") } catch { if error is Blocked { throw error }; XCTAssertEqual((error as NSError).code, 4) }
        // Classée sur l'erreur levée, jamais sur le drapeau d'annulation de l'appelant.
        try await assertJournals(rec, [["debut mlx_chargement", "erreur mlx_chargement cause=NSCocoaErrorDomain#4 attentes=0"]])
    }

    /// § 5, conséquences B4 : après l'échec, `release` vide le cache et programme le minuteur ; slot vide ensuite.
    func testFailureConsequences() async throws {
        let loader = Loader(), rec = Record(), sleep = Gate()
        let slot = makeSlot(loader, rec, sleep: sleep)
        loader.spareFrom(0)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        do { _ = try await acquire(slot, A, "A") } catch { if error is Blocked { throw error } }
        // `release` du `catch` d'`acquire` : `clearCache`, puis minuteur programmé (users revenu à zéro).
        XCTAssertEqual(rec.effects.filter { $0 != "sleep" }, ["cacheLimit", "clearCache"])   // `sleep` : départ du minuteur
        let timer = await slot.idleTimerForTests
        XCTAssertNotNil(timer, "minuteur programmé après l'échec")
        let status = await slot.status()
        XCTAssertNil(status.loading)
        // Minuteur échu, slot vide : aucune décharge (ni `clearCache` ni ligne), à distinguer d'un minuteur jamais programmé.
        try await until("minuteur démarré") { sleep.arrivals == 1 }
        sleep.open()
        try await settle(timer, "minuteur")
        XCTAssertEqual(rec.count("clearCache"), 1, "minuteur sur slot vide : pas de clearCache")
        // Demande sur slot vide : `unloadIfIdle` ne vide plus le cache ; `unload(directory:)` refuse ; `unload()` vide.
        await slot.unloadIfIdle()
        XCTAssertEqual(rec.count("clearCache"), 1, "unloadIfIdle sur slot vide")
        await slot.unload(directory: A)
        XCTAssertEqual(rec.count("clearCache"), 1, "unload(directory:) refusé")
        await slot.unload()
        XCTAssertEqual(rec.count("clearCache"), 2, "unload() vide le cache")
        XCTAssertEqual(rec.releases().count, 0)
        try await assertJournals(rec, [["debut mlx_chargement", "erreur mlx_chargement cause=NSCocoaErrorDomain#4 attentes=0"]])
        try await assertReleases(rec, [])
    }

    // MARK: - Libérations

    func testReleaseReasons() async throws {
        let loader = Loader(), rec = Record(), sleep = Gate()
        let slot = makeSlot(loader, rec, sleep: sleep)
        loader.spareFrom(0)
        // Changement : A gardé, B demandé.
        _ = try await acquire(slot, A, "A")
        _ = try await acquire(slot, B, "B")
        let afterChange = try await releaseSteps(rec, 1)
        XCTAssertEqual(afterChange, ["changement"])
        // Garde `users` : deux lectures en cours, demande refusée.
        await slot.unloadIfIdle()
        let v1 = await slot.status().loaded
        XCTAssertEqual(v1, B, "garde users")
        // `unload(directory:)` non correspondant : rien.
        await slot.unload(directory: A)
        let v2 = await slot.status().loaded
        XCTAssertEqual(v2, B, "unload(directory:) non correspondant")
        await slot.release()
        let pending = await slot.idleTimerForTests
        XCTAssertNil(pending)   // une lecture reste : pas de minuteur
        await slot.release()
        // Minuteur annulé par une nouvelle acquisition : il ne décharge pas.
        let cancelled = await slot.idleTimerForTests
        XCTAssertNotNil(cancelled)
        _ = try await acquire(slot, B, "B (cache)")
        let v3 = await slot.idleTimerForTests
        XCTAssertNil(v3)
        sleep.open()
        try await settle(cancelled, "minuteur annulé")
        let v4 = await slot.status().loaded
        XCTAssertEqual(v4, B, "minuteur annulé sans effet")
        // Minuteur échu : inactivité.
        await slot.release()
        let timer = await slot.idleTimerForTests
        try await settle(timer, "minuteur")
        let afterTimer = try await releaseSteps(rec, 2)
        XCTAssertEqual(afterTimer, ["changement", "inactivite"])
        let v5 = await slot.status().loaded
        XCTAssertNil(v5)
        // Demande.
        _ = try await acquire(slot, A, "A de nouveau")
        await slot.unload()
        let afterRequest = try await releaseSteps(rec, 3)
        XCTAssertEqual(afterRequest, ["changement", "demande", "inactivite"])
        let ops = Set(rec.releases().compactMap(\.op))
        XCTAssertEqual(ops.count, 3)
        for op in ops {
            XCTAssertEqual(rec.events(op).map(\.outcome), [.debut, .etape, .succes])
        }
        XCTAssertEqual(loader.calls, [A, B, A])
        try await assertJournals(rec, Array(repeating: ["debut mlx_chargement", "succes mlx_chargement attentes=0"], count: 3))
        try await assertReleases(rec, ["changement", "inactivite", "demande"])
    }

    /// Minuteur annulé alors que le slot est de nouveau inoccupé (acquisition puis retour) : l'ancien ne décharge pas.
    func testCancelledTimerFiringWhileIdleDoesNotUnload() async throws {
        let loader = Loader(), rec = Record(), sleeps = Sleeps()
        let slot = makeSlot(loader, rec, sleeps: sleeps)
        loader.spareFrom(0)
        _ = try await acquire(slot, A, "A")
        await slot.release()
        let first = await slot.idleTimerForTests
        // Barrière : le premier minuteur est dans son sommeil (porte 0) avant la nouvelle acquisition.
        try await until("premier minuteur endormi") { sleeps.gate(0).arrivals == 1 }
        _ = try await acquire(slot, A, "A (cache)")
        await slot.release()
        let second = await slot.idleTimerForTests
        XCTAssertNotNil(first); XCTAssertNotNil(second)
        try await until("second minuteur endormi") { sleeps.gate(1).arrivals == 1 }
        defer { sleeps.gate(0).open(); sleeps.gate(1).open() }   // aucune continuation laissée retenue
        sleeps.gate(0).open()
        try await settle(first, "premier minuteur")
        let kept = await slot.status().loaded
        XCTAssertEqual(kept, A, "minuteur annulé sans effet")
        XCTAssertEqual(rec.releases().count, 0)
        sleeps.gate(1).open()
        try await settle(second, "second minuteur")
        let steps = try await releaseSteps(rec, 1)
        XCTAssertEqual(steps, ["inactivite"])
        try await assertJournals(rec, [["debut mlx_chargement", "succes mlx_chargement attentes=0"]])
        try await assertReleases(rec, ["inactivite"])
    }

    /// Un rejoint arrivé après la réservation de l'issue ne compte pas et n'écrit rien.
    func testJoinAfterOutcomeIsIgnored() async throws {
        let rec = Record()
        let journal = ModelLoadJourney(.init(report: { e, _ in rec.add(e) }, wants: { _ in true }))
        journal.succeeded()
        journal.joined()
        XCTAssertEqual(journal.waitsForTests, 0)
        XCTAssertEqual(journal.extraFinishes, 0)
        let got = try await trail(rec, journal.op)
        XCTAssertEqual(got, ["debut mlx_chargement", "succes mlx_chargement attentes=0"])
    }

    /// Témoin du harnais, ordre imposé : décision de retenir prise → nettoyage → arrivée à la porte ; le chargement
    /// rend. Puis chargement après le nettoyage : il rend sans attendre.
    func testLoaderReleaseAllFreesEngagedAndLaterLoads() async throws {
        let loader = Loader(), pause = Gate()
        cleanups.append { loader.releaseAll(); pause.open() }
        loader.pauseAfterDecision { await pause.wait() }
        let engaged = Task { try await loader.load(A, []) }
        try await until("décision prise, attente pas encore commencée") { pause.arrivals == 1 }
        loader.releaseAll()
        pause.open()
        let first = try await settle(engaged, "chargement engagé avant le nettoyage")
        XCTAssertEqual(first.id, 0)
        let later = try await settle(Task { try await loader.load(A, []) }, "chargement après le nettoyage")
        XCTAssertEqual(later.id, 1)
        XCTAssertEqual(pause.arrivals, 1, "aucune décision de retenir après le nettoyage")
    }

    /// Porte de reprise absente par défaut : `GLMModel`, qui n'en passe pas, n'ajoute aucune suspension.
    func testResumeGateIsNilByDefault() {
        let effects = ModelSlot<Box>.Effects(load: { _, _ in Box(0) }, prepare: {}, clearCache: {}, idleSleep: {},
                                             gpu: { (0, 0) }, sink: .app)
        XCTAssertNil(effects.resumeGate)
    }

    func testStatusReadsStateAndProbe() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.spareFrom(0)
        let before = Date()
        _ = try await acquire(slot, A, "A")
        let s = await slot.status()
        XCTAssertEqual(s.loaded, A)
        XCTAssertTrue(s.inUse)
        XCTAssertEqual([s.gpuActiveMB, s.gpuCacheMB], [7, 3])
        let after = Date()
        XCTAssertGreaterThanOrEqual(s.lastUse[A] ?? .distantPast, before, "dernier usage = maintenant")
        XCTAssertLessThanOrEqual(s.lastUse[A] ?? .distantFuture, after, "dernier usage = maintenant")
    }

    // MARK: - Rendu exact

    func testRenderedLinesCarryNoData() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        let secret = NSError(domain: "DossierSecret", code: 7, userInfo: [NSLocalizedDescriptionKey: "MessageSecret /tmp/DossierSecret-A"])
        loader.fail(0, with: secret)
        loader.gate(0).open()
        do { _ = try await acquire(slot, A, "acquisition A") } catch { if error is Blocked { throw error } }
        loader.fail(1, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        loader.gate(1).open()
        do { _ = try await acquire(slot, A, "acquisition A") } catch { if error is Blocked { throw error } }
        loader.gate(2).open()
        _ = try await acquire(slot, A, "acquisition A")
        await slot.unload()
        try await until("lignes remises") { rec.events.filter { ![.debut, .etape].contains($0.outcome) }.count == 4 }
        let lines = rec.events.map { e -> String in
            DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
                .replacingOccurrences(of: #" op=[0-9a-f]{8}"#, with: " op=X", options: .regularExpression)
                .replacingOccurrences(of: #" t=\d+ms"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #" mem=\d+Mo"#, with: "", options: .regularExpression)
        }
        let stamp = "1970-01-01T00:00:00.000Z"
        // Oracle littéral (cause : domaine libre → `autre`, domaine Cocoa gardé avec son numéro).
        let expected = [
            "\(stamp) [info] [mlx] op=X étape=mlx_chargement issue=debut",
            "\(stamp) [erreur] [mlx] op=X étape=mlx_chargement issue=erreur cause=autre#7 attentes=0",
            "\(stamp) [info] [mlx] op=X étape=mlx_chargement issue=debut",
            "\(stamp) [erreur] [mlx] op=X étape=mlx_chargement issue=erreur cause=NSCocoaErrorDomain#4 attentes=0",
            "\(stamp) [info] [mlx] op=X étape=mlx_chargement issue=debut",
            "\(stamp) [info] [mlx] op=X étape=mlx_chargement issue=succes attentes=0",
            "\(stamp) [info] [mlx] op=X étape=mlx_liberation issue=debut",
            "\(stamp) [info] [mlx] op=X étape=demande issue=etape",
            "\(stamp) [info] [mlx] op=X étape=mlx_liberation issue=succes",
        ]
        // Ordre garanti par objet seulement : comparaison en multiplicité, puis par objet.
        XCTAssertEqual(lines.sorted(), expected.sorted())
        for e in rec.events {
            XCTAssertNil(e.parent)
            XCTAssertNil(e.ref)
            XCTAssertEqual(e.zone, .mlx)
        }
        XCTAssertFalse(lines.joined().contains("Secret"))
        XCTAssertFalse(lines.joined().contains("/tmp"))
        try await assertJournals(rec, [
            ["debut mlx_chargement", "erreur mlx_chargement cause=autre#7 attentes=0"],
            ["debut mlx_chargement", "erreur mlx_chargement cause=NSCocoaErrorDomain#4 attentes=0"],
            ["debut mlx_chargement", "succes mlx_chargement attentes=0"],
        ])
        try await assertReleases(rec, ["demande"])
    }
}

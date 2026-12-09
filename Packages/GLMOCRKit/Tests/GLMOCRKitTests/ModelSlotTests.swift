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
        var calls: [URL] { lock.withLock { urls } }
        func gate(_ k: Int) -> Gate { lock.withLock { if let g = gates[k] { return g }; let g = Gate(); gates[k] = g; return g } }
        func fail(_ k: Int, with error: Error) { lock.withLock { failures[k] = error } }
        func load(_ url: URL, _: Set<String>) async throws -> Box {
            let k: Int = lock.withLock { urls.append(url); return urls.count - 1 }
            await gate(k).wait()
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
        func gate(_ k: Int) -> Gate { lock.withLock { if let g = gates[k] { return g }; let g = Gate(); gates[k] = g; return g } }
        func sleep() async { let k: Int = lock.withLock { calls += 1; return calls - 1 }; await gate(k).wait() }
    }

    func makeSlot(_ loader: Loader, _ rec: Record, sleep: Gate = Gate(), resume: Gate? = nil, sleeps: Sleeps? = nil) -> ModelSlot<Box> {
        ModelSlot<Box>(effects: .init(
            load: { try await loader.load($0, $1) },
            prepare: { rec.note("cacheLimit") },
            clearCache: { rec.note("clearCache") },
            idleSleep: { rec.note("sleep"); if let sleeps { await sleeps.sleep() } else { await sleep.wait() } },
            gpu: { rec.note("gpu"); return (7, 3) },
            sink: .init(report: { e, _ in rec.add(e) }, wants: { _ in true }, created: { rec.created($0) }),
            resumeGate: resume.map { g in { await g.wait() } }))
    }

    /// Attend une condition d'état (bornée à 5 s) : jamais un délai fixe.
    func until(_ what: String, _ cond: () async -> Bool) async {
        let end = Date().addingTimeInterval(5)
        while !(await cond()) {
            if Date() > end { XCTFail("délai dépassé : \(what)"); return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    /// Suite des événements remis pour l'objet, attendue jusqu'à son issue.
    func trail(_ rec: Record, _ j: ModelLoadJourney) async -> [String] {
        await until("issue remise") { rec.events(j.op).contains { ![.debut, .etape].contains($0.outcome) } }
        return rec.events(j.op).map { e in
            ([e.outcome.rawValue, "\(e.step)"] + (e.cause == .aucune ? [] : ["cause=\(e.cause.text)"])
             + e.counts.map { "\($0.name)=\($0.value)" }).joined(separator: " ")
        }
    }

    /// Motifs des libérations remises, une fois `k` issues remises.
    func releaseSteps(_ rec: Record, _ k: Int) async -> [String] {
        await until("\(k) libérations remises") { rec.releases().filter { $0.outcome == .succes }.count == k }
        return rec.releases().filter { $0.outcome == .etape }.map { "\($0.step)" }.sorted()
    }

    // MARK: - Cache

    func testCacheHitCreatesNothing() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.gate(0).open()
        let first = try await slot.acquire(directory: A, extraEOSTokens: [])
        let second = try await slot.acquire(directory: A, extraEOSTokens: [])
        XCTAssertTrue(first === second)
        XCTAssertEqual(loader.calls, [A])
        XCTAssertEqual(rec.journals.count, 1)
        let trail = await trail(rec, rec.journals[0])
        XCTAssertEqual(trail, ["debut mlx_chargement", "succes mlx_chargement attentes=0"])
        XCTAssertEqual(rec.journals[0].extraFinishes, 0)
    }

    // MARK: - Rejoints

    func testJoinerWokenBeforeCreatorDoesNotConclude() async throws {
        let loader = Loader(), rec = Record(), resume = Gate()
        let slot = makeSlot(loader, rec, resume: resume)
        let creator = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("chargeur appelé") { loader.calls.count == 1 }
        let joiners = (0..<3).map { _ in Task { try await slot.acquire(directory: A, extraEOSTokens: []) } }
        let journal = rec.journals[0]
        await until("trois rejoints comptés") { journal.waitsForTests == 3 }
        loader.gate(0).open()
        await until("créateur retenu à la reprise") { resume.arrivals == 1 }
        var got: [Box] = []
        for joiner in joiners { got.append(try await joiner.value) }
        // Les rejoints ont rendu, l'issue de l'objet n'est pas réservée : ils ne concluent pas.
        XCTAssertFalse(journal.isClosed)
        resume.open()
        let mine = try await creator.value
        XCTAssertTrue(got.allSatisfy { $0 === mine })
        let trail = await trail(rec, journal)
        XCTAssertEqual(trail, ["debut mlx_chargement", "etape attente", "succes mlx_chargement attentes=3"])
        XCTAssertEqual(journal.extraFinishes, 0)
        XCTAssertEqual(rec.journals.count, 1)
        XCTAssertEqual(loader.calls, [A])
    }

    // MARK: - Abandons

    func testReplacedTasksReturnInReverseOrder() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        let a1 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A1 lancé") { loader.calls.count == 1 }
        let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
        await until("B lancé") { loader.calls.count == 2 }
        let a2 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A2 lancé") { loader.calls.count == 3 }
        loader.gate(2).open()
        let a2Box = try await a2.value
        loader.gate(1).open()
        let bBox = try await b.value
        loader.gate(0).open()
        let a1Box = try await a1.value
        // Résultats rendus inchangés : chacun reçoit le conteneur de sa tâche.
        XCTAssertEqual([a1Box.id, bBox.id, a2Box.id], [0, 1, 2])
        let j = rec.journals
        XCTAssertEqual(j.count, 3)
        let t0 = await trail(rec, j[0]), t1 = await trail(rec, j[1]), t2 = await trail(rec, j[2])
        XCTAssertEqual(t0, ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"])
        XCTAssertEqual(t1, ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"])
        XCTAssertEqual(t2, ["debut mlx_chargement", "succes mlx_chargement attentes=0"])
        XCTAssertTrue(j.allSatisfy { $0.extraFinishes == 0 })
        // L'ancien A1 n'est pas remis dans `loaded` : A2 est gardé (nouvel appel = cache, pas de chargement).
        let again = try await slot.acquire(directory: A, extraEOSTokens: [])
        XCTAssertTrue(again === a2Box)
        XCTAssertEqual(loader.calls.count, 3)
        XCTAssertEqual(rec.releases().count, 0)
    }

    func testUnloadTargetsLoadingTaskThatStillReturns() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        let a = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A lancé") { loader.calls.count == 1 }
        await slot.unload(directory: A)
        let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
        await until("B lancé") { loader.calls.count == 2 }
        loader.gate(0).open()
        let aBox = try await a.value
        XCTAssertEqual(aBox.id, 0)
        loader.gate(1).open()
        _ = try await b.value
        let t0 = await trail(rec, rec.journals[0]), t1 = await trail(rec, rec.journals[1])
        // Motif fixé au premier abandon (`libere`), jamais réécrit par la demande de B.
        XCTAssertEqual(t0, ["debut mlx_chargement", "annule mlx_chargement libere=1 attentes=0"])
        XCTAssertEqual(t1, ["debut mlx_chargement", "succes mlx_chargement attentes=0"])
        let status = await slot.status()
        XCTAssertEqual(status.loaded, B)
        XCTAssertEqual(rec.releases().count, 0)   // `unload` sans modèle gardé : pas de ligne…
        XCTAssertEqual(rec.effects.prefix(3), ["cacheLimit", "clearCache", "cacheLimit"])   // … mais son `clearCache`.
    }

    func testReplacedTaskThatFailsKeepsMotiveAndNewEntry() async throws {
        for failure in [NSError(domain: NSCocoaErrorDomain, code: 4) as Error, CancellationError()] {
            let loader = Loader(), rec = Record()
            let slot = makeSlot(loader, rec)
            loader.fail(0, with: failure)
            let a = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
            await until("A lancé") { loader.calls.count == 1 }
            let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
            await until("B lancé") { loader.calls.count == 2 }
            loader.gate(0).open()
            do { _ = try await a.value; XCTFail("A doit lever") } catch {
                // Erreur rendue inchangée.
                XCTAssertEqual((error as NSError).domain, (failure as NSError).domain)
                XCTAssertEqual((error as NSError).code, (failure as NSError).code)
            }
            let t0 = await trail(rec, rec.journals[0])
            XCTAssertEqual(t0, ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"])
            // L'échec de l'ancienne tâche n'efface pas l'entrée de la nouvelle (génération).
            let loading = await slot.status().loading
            XCTAssertEqual(loading, B)
            loader.gate(1).open()
            _ = try await b.value
        }
    }

    /// A1 → B → A2 : l'échec de A1 (même dossier que A2) n'efface pas l'entrée de A2 (génération, pas URL).
    func testFailureOfOldTaskKeepsSameDirectoryEntry() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        let a1 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A1 lancé") { loader.calls.count == 1 }
        let b = Task { try await slot.acquire(directory: B, extraEOSTokens: []) }
        await until("B lancé") { loader.calls.count == 2 }
        let a2 = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A2 lancé") { loader.calls.count == 3 }
        loader.gate(0).open()
        do { _ = try await a1.value; XCTFail("A1 doit lever") } catch { XCTAssertEqual((error as NSError).code, 4) }
        let loading = await slot.status().loading
        XCTAssertEqual(loading, A)
        // Un nouvel appel pour A rejoint A2 (pas de quatrième chargement).
        let joiner = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("rejoint de A2 compté") { rec.journals[2].waitsForTests == 1 }
        loader.gate(1).open(); loader.gate(2).open()
        _ = try await b.value
        let mine = try await a2.value, joined = try await joiner.value
        XCTAssertTrue(mine === joined)
        XCTAssertEqual(loader.calls.count, 3)
        let t0 = await trail(rec, rec.journals[0]), t2 = await trail(rec, rec.journals[2])
        XCTAssertEqual(t0, ["debut mlx_chargement", "annule mlx_chargement remplace=1 attentes=0"])
        XCTAssertEqual(t2, ["debut mlx_chargement", "etape attente", "succes mlx_chargement attentes=1"])
    }

    // MARK: - Échecs et § 5

    func testFailureWithJoinerThenNewTask() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        let creator = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A lancé") { loader.calls.count == 1 }
        let joiner = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("rejoint compté") { rec.journals.first?.waitsForTests == 1 }
        loader.gate(0).open()
        for t in [creator, joiner] {
            do { _ = try await t.value; XCTFail("doit lever") } catch { XCTAssertEqual((error as NSError).code, 4) }
        }
        let t0 = await trail(rec, rec.journals[0])
        XCTAssertEqual(t0, ["debut mlx_chargement", "etape attente", "erreur mlx_chargement cause=NSCocoaErrorDomain#4 attentes=1"])
        XCTAssertEqual(rec.journals[0].extraFinishes, 0)
        let status = await slot.status()
        XCTAssertNil(status.loading)   // § 5 : plus « en chargement… »
        XCTAssertNil(status.loaded)
        // Appel suivant : nouvelle tâche, nouveau chargement, nouvel objet.
        loader.gate(1).open()
        let box = try await slot.acquire(directory: A, extraEOSTokens: [])
        XCTAssertEqual(box.id, 1)
        XCTAssertEqual(loader.calls, [A, A])
        XCTAssertEqual(rec.journals.count, 2)
        let t1 = await trail(rec, rec.journals[1])
        XCTAssertEqual(t1, ["debut mlx_chargement", "succes mlx_chargement attentes=0"])
    }

    func testAttestedCancellationWithoutAbandon() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.fail(0, with: CancellationError())
        loader.gate(0).open()
        do { _ = try await slot.acquire(directory: A, extraEOSTokens: []); XCTFail("doit lever") } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let t0 = await trail(rec, rec.journals[0])
        XCTAssertEqual(t0, ["debut mlx_chargement", "annule mlx_chargement attentes=0"])
    }

    func testRealFailureOnCancelledCallerIsAnError() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        let caller = Task { try await slot.acquire(directory: A, extraEOSTokens: []) }
        await until("A lancé") { loader.calls.count == 1 }
        caller.cancel()
        loader.gate(0).open()
        do { _ = try await caller.value; XCTFail("doit lever") } catch { XCTAssertEqual((error as NSError).code, 4) }
        let t0 = await trail(rec, rec.journals[0])
        // Classée sur l'erreur levée, jamais sur le drapeau d'annulation de l'appelant.
        XCTAssertEqual(t0, ["debut mlx_chargement", "erreur mlx_chargement cause=NSCocoaErrorDomain#4 attentes=0"])
    }

    /// § 5, conséquences B4 : après l'échec, `release` vide le cache et programme le minuteur ; slot vide ensuite.
    func testFailureConsequences() async throws {
        let loader = Loader(), rec = Record(), sleep = Gate()
        let slot = makeSlot(loader, rec, sleep: sleep)
        loader.fail(0, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        loader.gate(0).open()
        do { _ = try await slot.acquire(directory: A, extraEOSTokens: []) } catch {}
        // `release` du `catch` d'`acquire` : `clearCache`, puis minuteur programmé (users revenu à zéro).
        XCTAssertEqual(rec.effects.filter { $0 != "sleep" }, ["cacheLimit", "clearCache"])   // `sleep` : départ du minuteur
        let timer = await slot.idleTimerForTests
        XCTAssertNotNil(timer)
        let status = await slot.status()
        XCTAssertNil(status.loading)
        // Minuteur échu, slot vide : aucune décharge (ni `clearCache` ni ligne), à distinguer d'un minuteur jamais programmé.
        await until("minuteur démarré") { rec.count("sleep") == 1 }
        sleep.open()
        await timer?.value
        XCTAssertEqual(rec.count("clearCache"), 1)
        // Demande sur slot vide : `unloadIfIdle` ne vide plus le cache ; `unload(directory:)` refuse ; `unload()` vide.
        await slot.unloadIfIdle()
        XCTAssertEqual(rec.count("clearCache"), 1)
        await slot.unload(directory: A)
        XCTAssertEqual(rec.count("clearCache"), 1)
        await slot.unload()
        XCTAssertEqual(rec.count("clearCache"), 2)
        XCTAssertEqual(rec.releases().count, 0)
    }

    // MARK: - Libérations

    func testReleaseReasons() async throws {
        let loader = Loader(), rec = Record(), sleep = Gate()
        let slot = makeSlot(loader, rec, sleep: sleep)
        (0..<3).forEach { loader.gate($0).open() }
        // Changement : A gardé, B demandé.
        _ = try await slot.acquire(directory: A, extraEOSTokens: [])
        _ = try await slot.acquire(directory: B, extraEOSTokens: [])
        let afterChange = await releaseSteps(rec, 1)
        XCTAssertEqual(afterChange, ["changement"])
        // Garde `users` : deux lectures en cours, demande refusée.
        await slot.unloadIfIdle()
        let v1 = await slot.status().loaded
        XCTAssertEqual(v1, B)
        // `unload(directory:)` non correspondant : rien.
        await slot.unload(directory: A)
        let v2 = await slot.status().loaded
        XCTAssertEqual(v2, B)
        await slot.release()
        let pending = await slot.idleTimerForTests
        XCTAssertNil(pending)   // une lecture reste : pas de minuteur
        await slot.release()
        // Minuteur annulé par une nouvelle acquisition : il ne décharge pas.
        let cancelled = await slot.idleTimerForTests
        XCTAssertNotNil(cancelled)
        _ = try await slot.acquire(directory: B, extraEOSTokens: [])
        let v3 = await slot.idleTimerForTests
        XCTAssertNil(v3)
        sleep.open()
        await cancelled?.value
        let v4 = await slot.status().loaded
        XCTAssertEqual(v4, B)
        // Minuteur échu : inactivité.
        await slot.release()
        let timer = await slot.idleTimerForTests
        await timer?.value
        let afterTimer = await releaseSteps(rec, 2)
        XCTAssertEqual(afterTimer, ["changement", "inactivite"])
        let v5 = await slot.status().loaded
        XCTAssertNil(v5)
        // Demande.
        _ = try await slot.acquire(directory: A, extraEOSTokens: [])
        await slot.unload()
        let afterRequest = await releaseSteps(rec, 3)
        XCTAssertEqual(afterRequest, ["changement", "demande", "inactivite"])
        let ops = Set(rec.releases().compactMap(\.op))
        XCTAssertEqual(ops.count, 3)
        for op in ops {
            XCTAssertEqual(rec.events(op).map(\.outcome), [.debut, .etape, .succes])
        }
    }

    /// Minuteur annulé alors que le slot est de nouveau inoccupé (acquisition puis retour) : l'ancien ne décharge pas.
    func testCancelledTimerFiringWhileIdleDoesNotUnload() async throws {
        let loader = Loader(), rec = Record(), sleeps = Sleeps()
        let slot = makeSlot(loader, rec, sleeps: sleeps)
        loader.gate(0).open()
        _ = try await slot.acquire(directory: A, extraEOSTokens: [])
        await slot.release()
        let first = await slot.idleTimerForTests
        _ = try await slot.acquire(directory: A, extraEOSTokens: [])
        await slot.release()
        let second = await slot.idleTimerForTests
        XCTAssertNotNil(first); XCTAssertNotNil(second)
        sleeps.gate(0).open()
        await first?.value
        let kept = await slot.status().loaded
        XCTAssertEqual(kept, A)
        XCTAssertEqual(rec.releases().count, 0)
        sleeps.gate(1).open()
        await second?.value
        let steps = await releaseSteps(rec, 1)
        XCTAssertEqual(steps, ["inactivite"])
    }

    /// Un rejoint arrivé après la réservation de l'issue ne compte pas et n'écrit rien.
    func testJoinAfterOutcomeIsIgnored() async throws {
        let rec = Record()
        let journal = ModelLoadJourney(.init(report: { e, _ in rec.add(e) }, wants: { _ in true }))
        journal.succeeded()
        journal.joined()
        XCTAssertEqual(journal.waitsForTests, 0)
        XCTAssertEqual(journal.extraFinishes, 0)
        let trail = await trail(rec, journal)
        XCTAssertEqual(trail, ["debut mlx_chargement", "succes mlx_chargement attentes=0"])
    }

    func testStatusReadsStateAndProbe() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        loader.gate(0).open()
        _ = try await slot.acquire(directory: A, extraEOSTokens: [])
        let s = await slot.status()
        XCTAssertEqual(s.loaded, A)
        XCTAssertTrue(s.inUse)
        XCTAssertEqual([s.gpuActiveMB, s.gpuCacheMB], [7, 3])
        XCTAssertNotNil(s.lastUse[A])
    }

    // MARK: - Rendu exact

    func testRenderedLinesCarryNoData() async throws {
        let loader = Loader(), rec = Record()
        let slot = makeSlot(loader, rec)
        let secret = NSError(domain: "DossierSecret", code: 7, userInfo: [NSLocalizedDescriptionKey: "MessageSecret /tmp/DossierSecret-A"])
        loader.fail(0, with: secret)
        loader.gate(0).open()
        do { _ = try await slot.acquire(directory: A, extraEOSTokens: []) } catch {}
        loader.fail(1, with: NSError(domain: NSCocoaErrorDomain, code: 4))
        loader.gate(1).open()
        do { _ = try await slot.acquire(directory: A, extraEOSTokens: []) } catch {}
        loader.gate(2).open()
        _ = try await slot.acquire(directory: A, extraEOSTokens: [])
        await slot.unload()
        await until("lignes remises") { rec.events.filter { ![.debut, .etape].contains($0.outcome) }.count == 4 }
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
    }
}

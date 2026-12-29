// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import OCRKit

/// Réservation commune voix de l'app / modèles MLX (PLAN-VOIX-001) : un chargement MLX arrête la voix et attend qu'elle
/// rende la réservation ; pendant tout un chargement (même annulé), aucune voix ; jamais deux voix.
final class HeavyModelGateTests: XCTestCase {
    func testModelLoadStopsVoiceAndWaitsForRelease() async throws {
        let gate = HeavyModelGate()
        let stopped = expectation(description: "voix arrêtée")
        let reserved = await gate.reserveVoice(stop: { stopped.fulfill() })
        let token = try XCTUnwrap(reserved)
        let second = await gate.reserveVoice(stop: {})
        XCTAssertNil(second)                                            // une seule voix
        let load = Task { await gate.whileLoadingModel { true } }
        await fulfillment(of: [stopped], timeout: 2)
        try await Task.sleep(nanoseconds: 50_000_000)
        let stillActive = await gate.voiceActive
        XCTAssertTrue(stillActive)                                      // le chargement attend encore
        await gate.releaseVoice(token + 1)                              // mauvais jeton : rien
        let stillActive2 = await gate.voiceActive
        XCTAssertTrue(stillActive2)
        await gate.releaseVoice(token)
        let loaded = await load.value
        XCTAssertTrue(loaded)
        let free = await gate.voiceActive
        XCTAssertFalse(free)
    }

    /// Avis Codex (passage 2) : un chargement annulé mais encore en cours bloque la voix jusqu'à sa vraie fin.
    func testCancelledLoadStillBlocksVoiceUntilItReallyEnds() async throws {
        let gate = HeavyModelGate()
        // Porte qui ne réagit pas à l'annulation (revue Codex, passage 3) : le chargement reste suspendu jusqu'à `open`.
        final class Door: @unchecked Sendable {
            private let lock = NSLock()
            private var waiter: CheckedContinuation<Void, Never>?
            private var opened = false
            func wait() async {
                await withCheckedContinuation { c in
                    lock.lock(); defer { lock.unlock() }
                    if opened { c.resume() } else { waiter = c }
                }
            }
            func open() { lock.lock(); opened = true; let w = waiter; waiter = nil; lock.unlock(); w?.resume() }
        }
        let door = Door()
        let started = expectation(description: "chargement commencé")
        let load = Task {
            try await gate.whileLoadingModel {
                started.fulfill()
                await door.wait()
                try Task.checkCancellation()
                return 1
            }
        }
        await fulfillment(of: [started], timeout: 2)
        load.cancel()
        try await Task.sleep(nanoseconds: 50_000_000)
        let during = await gate.reserveVoice(stop: {})
        XCTAssertNil(during)                                            // chargement annulé mais pas fini : refus
        door.open()
        _ = try? await load.value
        let after = await gate.reserveVoice(stop: {})
        XCTAssertNotNil(after)
    }

    func testModelLoadWithoutVoiceDoesNotWait() async {
        let gate = HeavyModelGate()
        let value = await gate.whileLoadingModel { 7 }
        XCTAssertEqual(value, 7)
        let token = await gate.reserveVoice(stop: {})
        XCTAssertNotNil(token)
    }
}

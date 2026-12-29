// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import OCRKit
import XCTest

/// LECTURE-DUO-001 : enchaînement des deux IA sur un document, avec des IA factices. Le journal dit qui est en mémoire.
@MainActor
final class DeepChainTests: XCTestCase {
    private struct Boom: Error {}

    private final class Bench {
        var log: [String] = [], disk: [Int: DeepReading.Exchange] = [:], done: [Int: String] = [:], failures: [Int] = []
        var loaded: DeepChain.Stage?, overlap = false, peak = 0
        var failFirst: Set<Int> = [], failSecond: Set<Int> = [], failFinish: Set<Int> = [], plain: Set<Int> = []
        /// Appelé pendant la lecture d'une page (arrêt au milieu).
        var during: ((DeepChain.Stage, Int) -> Void)?

        private func enter(_ stage: DeepChain.Stage, _ page: Int) {
            if let loaded, loaded != stage { overlap = true }
            loaded = stage
            log.append("\(stage == .first ? "O" : "P")\(page)")
            during?(stage, page)
        }

        func run(_ pages: [Int], batch: Int = 2) async {
            await DeepChain.run(pages: pages, batch: batch, effects: .init(
                first: { [self] page in
                    enter(.first, page)
                    await Task.yield()
                    if failFirst.contains(page) { throw Boom() }
                    return .init(state: .ok, zones: [.init(kind: "vertical_text", box: [0, 0, 9, 9], text: "天井の高さ")], wanted: plain.contains(page) ? [] : [0])
                },
                second: { [self] page, exchange in
                    enter(.second, page)
                    await Task.yield()
                    if failSecond.contains(page) { throw Boom() }
                    return exchange.wanted.reduce(into: [:]) { $0[$1] = .init(text: "天井の高さ。", state: .ok) }
                },
                release: { [self] stage in log.append(stage == .first ? "-O" : "-P"); if loaded == stage { loaded = nil } },
                load: { [self] in disk[$0] }, save: { [self] exchange, page in
                    var kept = exchange
                    if disk[page] == nil { kept.base = "départ" }  // comme l'app : posée au premier enregistrement
                    disk[page] = kept
                    return kept
                },
                finish: { [self] result, page in
                    if failFinish.contains(page) { throw Boom() }
                    done[page] = result.markdown
                },
                failed: { [self] page, _ in failures.append(page) },
                progress: { [self] _, n in peak = max(peak, n) }))
        }
    }

    /// Par lots, l'une puis l'autre, chacune libérée avant que l'autre commence.
    func testOrderAndMemory() async {
        let b = Bench()
        await b.run([0, 1, 2])
        XCTAssertEqual(b.log, ["O0", "O1", "-O", "P0", "P1", "-P", "O2", "-O", "P2", "-P"])
        XCTAssertFalse(b.overlap)
        XCTAssertNil(b.loaded)
        XCTAssertEqual(b.done, [0: "天井の高さ。", 1: "天井の高さ。", 2: "天井の高さ。"])
        XCTAssertEqual(b.peak, 3)
    }

    /// Rien à relire : Paddle n'est même pas chargé, la page est finie quand même.
    func testSecondNotLoadedWhenNothingIsWanted() async {
        let b = Bench()
        b.plain = [0, 1]
        await b.run([0, 1])
        XCTAssertEqual(b.log, ["O0", "O1", "-O"])
        XCTAssertEqual(b.done.count, 2)
    }

    func testFailureOfOnePageDoesNotStopTheBook() async {
        let b = Bench()
        b.failFirst = [0]; b.failSecond = [1]
        await b.run([0, 1, 2])
        XCTAssertEqual(b.failures, [0, 1])
        XCTAssertEqual(Set(b.done.keys), [2])
        XCTAssertNil(b.loaded)
        // Reprise : la page 1 ne repasse que chez Paddle, la page 0 refait tout.
        b.log = []; b.failFirst = []; b.failSecond = []
        await b.run([0, 1])
        XCTAssertEqual(b.log, ["O0", "-O", "P0", "P1", "-P"])
        XCTAssertEqual(b.done.count, 3)
    }

    /// Écriture finale refusée : signalée, et la reprise ne relit rien.
    func testFinishFailureKeepsBothReadings() async {
        let b = Bench()
        b.failFinish = [0]
        await b.run([0])
        XCTAssertEqual(b.failures, [0])
        XCTAssertNotNil(b.disk[0]?.second)
        XCTAssertEqual(b.disk[0]?.base, "départ", "empreinte perdue à l'enregistrement de Paddle : reprise refusée")
        b.log = []; b.failFinish = []
        await b.run([0])
        XCTAssertEqual(b.log, [])
        XCTAssertEqual(b.done[0], "天井の高さ。")
    }

    /// Arrêt pendant une lecture : ni texte partiel, ni panne affichée, et le modèle est libéré ; puis la reprise finit.
    func testStopAndResume() async {
        for (stage, page) in [(DeepChain.Stage.first, 1), (.second, 1)] {
            let b = Bench()
            var task: Task<Void, Never>?
            b.during = { if $0 == stage, $1 == page { task?.cancel() } }
            task = Task { await b.run([0, 1, 2, 3]) }
            await task?.value
            XCTAssertNil(b.done[1])
            XCTAssertEqual(b.failures, [])
            XCTAssertNil(b.loaded, "modèle encore en mémoire après l'arrêt")
            XCTAssertNil(stage == .first ? b.disk[1] : b.disk[1]?.second.map { _ in b.disk[1]! })
            b.during = nil; b.log = []
            await b.run([0, 1, 2, 3].filter { b.done[$0] == nil })
            XCTAssertEqual(b.done.count, 4)
            XCTAssertEqual(b.log.filter { $0 == "O0" }, [], "page déjà lue, relue pour rien")
            XCTAssertFalse(b.overlap)
        }
    }

    func testExchangeSurvivesDisk() throws {
        let page = DeepReading.Exchange(state: .loop, zones: [.init(kind: "table", box: [1, 2, 3, 4], text: "床")],
                                        pictures: [3: .init(text: "図", state: .cut)], wanted: [0], second: [0: .init(text: "壁", state: .ok)])
        XCTAssertEqual(try JSONDecoder().decode(DeepReading.Exchange.self, from: JSONEncoder().encode(page)), page)
    }
}

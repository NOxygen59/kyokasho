// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import OCRKit

/// Pages en boucle gardées avec le livre (demandes R-8 à R-10 de NOxygen59, 14/12/2026).
final class LoopCheckTests: XCTestCase {
    private let loop = String(repeating: "の", count: 100)

    private func scan(_ texts: [Int: [String: String]], pages: [Int]? = nil) -> RepetitionDetector.Scan {
        RepetitionDetector.scan(pages: pages ?? texts.keys.sorted(), readers: ["ovis", "fr"], ocrReader: "ovis",
                                read: { texts[$0]?[$1] }, corrected: { _ in false })
    }

    private func report(_ texts: [Int: [String: String]]) -> DocumentAnalysis {
        var report = DocumentAnalysis(documentId: "livre")
        for page in texts.keys {
            var entry = DocumentAnalysis.Page(source: page, baseEngine: "test")
            entry.lines = 10
            entry.confirmed = 10
            report.pages[page] = entry
        }
        report.loopCheck = LoopCheck(date: Date(timeIntervalSince1970: 0), scan: scan(texts))
        return report
    }

    func testReliabilityFallsWithALoopAndComesBack() {
        var report = report([0: ["ovis": "本文です。"], 1: ["ovis": loop]])
        XCTAssertEqual(report.reliabilityPercent, 50)
        XCTAssertEqual(report.reliability(of: report.pages[1]!), 0)
        // Page relue sans boucle : seul son résultat change.
        report.loopCheck?.replace([1], with: scan([1: ["ovis": "直した本文です。"]]), checked: Date(timeIntervalSince1970: 9))
        XCTAssertEqual(report.loops, [])
        XCTAssertEqual(report.reliabilityPercent, 100)
        XCTAssertEqual(report.loopCheck?.date, Date(timeIntervalSince1970: 0), "« Dernière vérification » reste la recherche complète")
    }

    func testRejectedPageStaysAwayUntilItsTextChanges() {
        var report = report([3: ["ovis": loop, "fr": loop]])
        report.rejectLoops(page: 3)
        XCTAssertEqual(report.loops, [])
        XCTAssertEqual(report.rejectedLoops.map(\.page), [3])
        XCTAssertEqual(report.reliabilityPercent, 100)
        // Page déplacée puis nouvelle recherche, même texte : toujours écartée.
        report.movePages { $0 + 5 }
        report.loopCheck = LoopCheck(date: Date(), scan: scan([8: ["ovis": loop, "fr": loop]]))
        XCTAssertEqual(report.loops, [])
        // La traduction refaite boucle encore : elle seule revient.
        report.loopCheck = LoopCheck(date: Date(), scan: scan([8: ["ovis": loop, "fr": loop + "い"]]))
        XCTAssertEqual(report.loops.first?.sources.map(\.reader), ["fr"])
        XCTAssertEqual(report.rejectedLoops.first?.sources.map(\.reader), ["ovis"])
    }

    func testRejectionCanBeUndone() {
        var report = report([1: ["ovis": loop], 2: ["ovis": loop + "い"]])
        report.rejectLoops(page: 1)
        report.rejectLoops(page: 2)
        report.restoreLoops(page: 1)
        XCTAssertEqual(report.loops.map(\.page), [1])
        XCTAssertEqual(report.rejectedLoops.map(\.page), [2])
    }

    /// Revue Codex B2 : deux pages peuvent répéter exactement le même texte.
    func testSameTextOnTwoPagesIsRejectedSeparately() {
        var report = report([1: ["ovis": loop], 2: ["ovis": loop]])
        report.rejectLoops(page: 1)
        XCTAssertEqual(report.loops.map(\.page), [2])
        XCTAssertEqual(report.reliabilityPercent, 50)
        report.rejectLoops(page: 2)
        report.restoreLoops(page: 1)
        XCTAssertEqual(report.loops.map(\.page), [1])
        XCTAssertEqual(report.rejectedLoops.map(\.page), [2])
    }

    /// Revue Codex B5 : seules les pages revenues restent à réexaminer ; le reste du résultat tient.
    func testReturnedPagesWaitForTheirOwnCheck() {
        var report = report([0: ["ovis": loop]])
        report.movePages(returned: [0]) { $0 + 1 }
        XCTAssertEqual(report.loops.map(\.page), [1])
        XCTAssertEqual(report.loopCheck?.pending, [0])
        report.movePages { $0 + 2 }
        XCTAssertEqual(report.loopCheck?.pending, [2])
        report.loopCheck?.replace([2, 3], with: scan([:]), checked: Date())
        XCTAssertNil(report.loopCheck?.pending)
    }

    func testPagesFollowInsertionsAndRemovals() {
        var report = report([1: ["ovis": loop], 4: ["ovis": loop]])
        report.movePages { $0 == 1 ? nil : $0 + 2 }
        XCTAssertEqual(report.loops.map(\.page), [6])
    }

    /// Revue Codex, passage 3 : sans ligne comparée, pas de « 100 % ».
    func testNothingComparedIsNotMeasured() {
        var report = DocumentAnalysis(documentId: "livre")
        report.pages[0] = .init(source: 0, baseEngine: "pdf")
        XCTAssertFalse(report.isMeasured)
        XCTAssertTrue(self.report([0: ["ovis": loop]]).isMeasured)
    }

    /// Passage 3 : le texte des illustrations suit sa page, revient avec elle, et un reste hors du livre ne bloque rien.
    func testImageTextFollowsItsPage() {
        var saved = DocumentAnalysis(documentId: "livre")
        saved.imageText = [0: ["図"], 1: ["表"], 9: ["reste"]]
        var live = saved
        live.movePages { $0 == 1 ? 0 : nil }
        XCTAssertEqual(live.imageText, [0: ["表"]])
        XCTAssertEqual(saved.pageNumbers, [])
        live.movePages(returned: [0]) { $0 + 1 }
        live.recoverPage(from: saved, page: 0, at: 0)
        XCTAssertEqual(live.imageText, [0: ["図"], 1: ["表"]])
    }

    func testEmptyBookReadLaterIsNoLongerEmpty() {
        var check = LoopCheck(date: Date(), scan: scan([:]))
        XCTAssertEqual(check.examined, 0)
        check.late = true
        check.replace([0], with: scan([0: ["ovis": "本文です。"]]), checked: Date())
        XCTAssertEqual(check.examined, 1)
        XCTAssertNil(check.late)
    }

    func testHistoryKeepsTheLastTwenty() {
        var report = DocumentAnalysis(documentId: "livre")
        for n in 0..<25 { report.recordLoops(.init(date: Date(), kind: .search, pages: n)) }
        XCTAssertEqual(report.loopEvents?.map(\.pages), Array(5..<25))
    }

    /// Un rapport d'avant se relit, et le nouveau survit à l'aller-retour.
    func testReportsFromBeforeStillOpen() throws {
        var plain = DocumentAnalysis(documentId: "livre")
        let old = try JSONEncoder().encode(plain)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("loop"))
        XCTAssertNil(try JSONDecoder().decode(DocumentAnalysis.self, from: old).loopCheck)
        plain = report([1: ["ovis": loop]])
        plain.rejectLoops(page: 1)
        plain.recordLoops(.init(date: Date(timeIntervalSince1970: 5), kind: .retry, pages: 3, fixed: 2))
        let read = try JSONDecoder().decode(DocumentAnalysis.self, from: JSONEncoder().encode(plain))
        XCTAssertEqual(read.loopCheck, plain.loopCheck)
        XCTAssertEqual(read.loopEvents, plain.loopEvents)
        XCTAssertEqual(read.rejectedLoops.map(\.page), [1])
    }
}

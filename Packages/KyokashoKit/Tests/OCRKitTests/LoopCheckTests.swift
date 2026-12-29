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
        report.loopCheck?.replace([1], with: scan([1: ["ovis": "直した本文です。"]]), texts: 1, checked: Date(timeIntervalSince1970: 9))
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
        report.loopCheck?.replace([2, 3], with: scan([:]), texts: 1, checked: Date())
        XCTAssertNil(report.loopCheck?.pending)
    }

    func testPagesFollowInsertionsAndRemovals() {
        var report = report([1: ["ovis": loop], 4: ["ovis": loop]])
        report.movePages { $0 == 1 ? nil : $0 + 2 }
        XCTAssertEqual(report.loops.map(\.page), [6])
    }

    private struct Locked: Error {}

    /// Passage 4, B2 : un texte devenu illisible garde sa boucle connue, donc la fiabilité ne remonte pas toute seule.
    func testUnreadableTextKeepsItsKnownLoop() {
        var report = report([0: ["ovis": "本文です。"], 1: ["ovis": "本文です。", "fr": loop]])
        let locked = RepetitionDetector.scan(pages: [0, 1], readers: ["ovis", "fr"], ocrReader: "ovis",
                                             read: { page, reader in if page == 1, reader == "fr" { throw Locked() }; return "本文です。" },
                                             corrected: { _ in false })
        for partial in [false, true] {
            if partial { report.loopCheck?.replace([1], with: locked, texts: 1, checked: Date()) }
            else { report.loopCheck = LoopCheck(date: Date(), scan: locked, previous: report.loopCheck) }
            XCTAssertEqual(report.loops.map(\.page), [1])
            XCTAssertEqual(report.reliabilityPercent, 50)
            XCTAssertEqual(report.loopCheck?.unreadable, 1)
            XCTAssertEqual(report.loopCheck?.pending, [1], "réessayée même si son fichier n'est pas réécrit")
        }
        report.loopCheck?.replace([1], with: scan([1: ["ovis": "本文です。", "fr": "Texte."]]), texts: 1, checked: Date())
        XCTAssertEqual(report.loops, [])
        XCTAssertEqual(report.loopCheck?.unreadable, 0)
        XCTAssertNil(report.loopCheck?.pending)
    }

    /// Passage 4, B1 : la correction à la main cache la lecture en boucle ; annulée, la page est réexaminée.
    func testCorrectedPageIsCheckedAgainEveryTime() {
        let corrected = RepetitionDetector.scan(pages: [0, 1], readers: ["ovis"], ocrReader: "ovis",
                                                read: { page, _ in page == 1 ? self.loop : "本文です。" }, corrected: { $0 == 1 })
        var check = LoopCheck(date: Date(), scan: corrected)
        XCTAssertEqual(check.pages, [])
        XCTAssertEqual(check.pending, [1])
        check.replace([1], with: scan([1: ["ovis": loop]]), texts: 1, checked: Date())
        XCTAssertEqual(check.pages.map(\.page), [1])
        XCTAssertNil(check.pending)
        // Corrigée entre l'examen et la publication : pareil.
        XCTAssertEqual(scan([1: ["ovis": loop]]).dropping(reader: "ovis") { _ in true }.corrected, [1])
    }

    /// Passage 5, B1 : boucle connue, corrigée à la main, correction annulée, puis lecture refusée : la boucle revient.
    func testLoopHiddenByACorrectionComesBackEvenUnreadable() throws {
        var report = report([1: ["ovis": loop]])
        func again(corrected: Bool) -> RepetitionDetector.Scan {
            RepetitionDetector.scan(pages: [1], readers: ["ovis"], ocrReader: "ovis", read: { _, _ in throw Locked() }, corrected: { _ in corrected })
        }
        report.loopCheck?.replace([1], with: again(corrected: true), texts: 1, checked: Date())
        XCTAssertEqual(report.loops, [])
        XCTAssertEqual(report.reliabilityPercent, 100)
        report = try JSONDecoder().decode(DocumentAnalysis.self, from: JSONEncoder().encode(report))
        report.movePages { $0 + 1 }
        report.movePages { $0 - 1 }
        report.loopCheck?.replace([1], with: again(corrected: false), texts: 1, checked: Date())
        XCTAssertEqual(report.loops.map(\.page), [1])
        report.loopCheck?.replace([1], with: scan([1: ["ovis": "本文です。"]]), texts: 1, checked: Date())
        XCTAssertEqual(report.loopCheck?.pages, [])
    }

    /// Passage 5, B2 : la seule page illisible est retirée du livre ; un examen sans page efface l'avis.
    func testRemovedUnreadablePageLeavesNoWarning() {
        var report = DocumentAnalysis(documentId: "livre")
        report.loopCheck = LoopCheck(date: Date(), scan: RepetitionDetector.scan(
            pages: [0], readers: ["ovis"], ocrReader: "ovis", read: { _, _ in throw Locked() }, corrected: { _ in false }))
        report.movePages { _ in nil }
        XCTAssertNil(report.loopCheck?.pending)
        report.loopCheck?.replace([], with: scan([:]), texts: 0, checked: Date())
        XCTAssertEqual(report.loopCheck?.unreadable, 0)
        XCTAssertEqual(report.loopCheck?.examined, 0)
    }

    /// Passage 4, B3 : la page restaurée revient avec sa boucle, pas seulement avec son vote.
    func testRestoredPageComesBackWithItsLoop() {
        let saved = report([0: ["ovis": loop], 1: ["ovis": "本文です。"]])
        var live = saved
        live.pages[0] = nil
        live.movePages { $0 == 1 ? 0 : nil }
        live.movePages(returned: [0]) { $0 + 1 }
        live.pages[0] = saved.pages[0]
        live.recoverPage(from: saved, page: 0, at: 0)
        XCTAssertEqual(live.loops.map(\.page), [0])
        XCTAssertEqual(live.reliabilityPercent, 50)
        XCTAssertEqual(live.loopCheck?.pending, [0])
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
        check.replace([0], with: scan([0: ["ovis": "本文です。"]]), texts: 1, checked: Date())
        XCTAssertEqual(check.examined, 1)
        XCTAssertNil(check.late)
    }

    /// Relecture finale : les textes du livre sont recomptés ; la seule page lue retirée, il n'y a plus rien à examiner.
    func testExaminableTextsFollowTheFiles() {
        func count(_ files: String...) -> Int {
            LoopCheck.examinable(files: files, ocrReader: "ovisocr2", correctedReader: "ovisedit", translations: ["fr", "en"])
        }
        XCTAssertEqual(count(), 0)
        XCTAssertEqual(count("ovisocr2-0.md", "ovisocr2-10.md", "fr-0.md"), 3)
        XCTAssertEqual(count("ovisocr2-3.md", "ovisedit-3.md"), 0, "lecture cachée par sa correction")
        XCTAssertEqual(count("ovisocr2-3.md", "ovisedit-3.md", "en-3.md", "ovisocr2-13.md"), 2)
        XCTAssertEqual(count("glmocr-1.md", ".DS_Store", "fr-1.txt", "ovisocr2-01.md", "ovisocr2-.md"), 0)
        var check = LoopCheck(date: Date(), scan: scan([0: ["ovis": "本文です。"]]))
        XCTAssertEqual(check.examined, 1)
        check.replace([], with: scan([:]), texts: 0, checked: Date())
        XCTAssertEqual(check.examined, 0)
    }

    /// Relecture finale : la langue normalise les textes ; la changer refait l'examen, une horloge reculée aussi.
    func testLanguageChangeChecksEveryText() {
        let then = Date(timeIntervalSince1970: 1_000), now = then.addingTimeInterval(60)
        var check = LoopCheck(date: then, scan: scan([:]), language: .automatic)
        XCTAssertEqual(check.changes(language: .automatic, now: now), then)
        XCTAssertEqual(check.changes(language: .japanese, now: now), .distantPast)
        XCTAssertEqual(check.changes(language: .automatic, now: then.addingTimeInterval(-1)), .distantPast)
        check.language = nil
        XCTAssertEqual(check.changes(language: .japanese, now: now), .distantPast)
        // L'exemple de Codex : deux variantes d'un même signe, une seule ligne une fois normalisée.
        let raw = Array(repeating: "図の説明\n图の説明", count: 2).joined(separator: "\n")
        XCTAssertNil(RepetitionDetector.find(in: raw))
        XCTAssertNotNil(RepetitionDetector.find(in: JapaneseOCRText.normalize(raw)))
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

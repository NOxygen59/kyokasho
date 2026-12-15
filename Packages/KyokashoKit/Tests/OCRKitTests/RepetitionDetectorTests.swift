// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import OCRKit

/// PLAN-OVIS-BOUCLES-001, étape 1 : détecteur de lectures en boucle. Exemples inventés (DEC-06 non fourni).
final class RepetitionDetectorTests: XCTestCase {
    private let page = "## 第3章 階段\n\n階段の踏面と蹴上げの寸法は、建築基準法で定められている。\n"

    func testSingleCharacterLoop() {
        let found = RepetitionDetector.find(in: page + String(repeating: "の", count: 200))
        XCTAssertEqual(found?.signal, .motif)
        XCTAssertEqual(found?.excerpt, "ののの")
    }

    func testJapaneseWordLoop() {
        let found = RepetitionDetector.find(in: page + String(repeating: "踏面と蹴上げ、", count: 30))
        XCTAssertEqual(found?.signal, .motif)
        XCTAssertTrue(found?.excerpt.contains("踏面") ?? false)
    }

    func testFrenchSentenceLoop() {
        let text = "Les escaliers. " + String(repeating: "La marche est fixée par une vis. ", count: 12)
        XCTAssertEqual(RepetitionDetector.find(in: text)?.signal, .motif)
    }

    func testRepeatedLineNotAdjacent() {
        let text = (0..<5).map { "問\($0 + 1). 次の文を読みなさい。\n手すりの高さを答えよ。" }.joined(separator: "\n")
        let found = RepetitionDetector.find(in: text)
        XCTAssertEqual(found, .init(signal: .ligne, excerpt: "手すりの高さを答えよ。"))
    }

    func testNoFalseAlarms() {
        let table = "| 部位 | 寸法 |\n|---|---|\n" + (1...20).map { "| 段\($0) | \($0 * 10) mm |" }.joined(separator: "\n")
        XCTAssertNil(RepetitionDetector.find(in: table), "tableau")
        let questions = (1...12).map { "問\($0). 階段の寸法について述べよ（\($0)）。" }.joined(separator: "\n")
        XCTAssertNil(RepetitionDetector.find(in: questions), "questions numérotées")
        XCTAssertNil(RepetitionDetector.find(in: "コーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーヒー"), "ー long")
        XCTAssertNil(RepetitionDetector.find(in: String(repeating: "-", count: 80) + "\n" + String(repeating: "・", count: 50)), "mise en forme")
        XCTAssertNil(RepetitionDetector.find(in: ""), "page vide")
        XCTAssertNil(RepetitionDetector.find(in: "ははは"), "page courte")
        XCTAssertNil(RepetitionDetector.find(in: page + "ははは、そうですね。" + page), "rire ordinaire")
        XCTAssertNil(RepetitionDetector.find(in: "---\n---\n---\n---\n"), "lignes de mise en forme")
    }

    func testShortRepeatBelowThreshold() {
        // 7 copies d'un bloc de 2 caractères : sous le seuil de 8.
        XCTAssertNil(RepetitionDetector.find(in: page + String(repeating: "あい", count: 7) + page))
    }

    func testScanSkipsCorrectedReadingButKeepsItsTranslations() {
        let loop = String(repeating: "の", count: 100), clean = page
        let files: [String: String] = ["0-ovis": loop, "0-fr": clean, "1-ovis": loop, "1-fr": "Texte. " + String(repeating: "Encore une fois. ", count: 10),
                                       "2-ovis": clean, "3-fr": loop]
        let found = RepetitionDetector.scan(pageCount: 4, readers: ["ovis", "fr", "en"], ocrReader: "ovis",
                                            read: { files["\($0)-\($1)"] }, corrected: { $0 == 1 }).loops
        XCTAssertEqual(found.map(\.page), [0, 1, 3])
        XCTAssertEqual(found[0].sources.map(\.reader), ["ovis"])
        XCTAssertEqual(found[1].sources.map(\.reader), ["fr"], "lecture corrigée à la main non examinée")
        XCTAssertEqual(found[2].sources.map(\.reader), ["fr"])
        var calls = 0
        XCTAssertEqual(RepetitionDetector.scan(pageCount: 4, readers: ["ovis"], ocrReader: "ovis", read: { _, _ in loop },
                                               corrected: { _ in false }, cancelled: { calls += 1; return calls > 2 }).loops.count, 2)
    }

    /// Revue Codex B1 : un texte illisible est compté, jamais pris pour une page sans boucle.
    func testScanCountsUnreadableTexts() {
        struct Broken: Error {}
        let result = RepetitionDetector.scan(pageCount: 3, readers: ["ovis", "fr"], ocrReader: "ovis",
                                             read: { page, reader in
                                                 if page == 1 && reader == "fr" { throw Broken() }
                                                 return page == 2 ? String(repeating: "の", count: 100) : nil
                                             }, corrected: { _ in false })
        XCTAssertEqual(result.unreadable, 1)
        XCTAssertEqual(result.examined, 2)
        XCTAssertEqual(result.loops.map(\.page), [2])
        // Revue Codex B1 (passage 2) : rien à examiner n'est pas « aucune boucle ».
        XCTAssertEqual(RepetitionDetector.scan(pageCount: 3, readers: ["ovis"], ocrReader: "ovis", read: { _, _ in nil },
                                               corrected: { _ in false }).examined, 0)
    }

    /// Revue Codex B2 : une correction écrite pendant la lecture d'Ovis écarte ce résultat, pas les traductions.
    func testScanDropsReadingCorrectedMeanwhile() {
        let loop = String(repeating: "の", count: 100)
        var correctedNow = false
        let result = RepetitionDetector.scan(pageCount: 1, readers: ["ovis", "fr"], ocrReader: "ovis",
                                             read: { _, reader in
                                                 if reader == "ovis" { correctedNow = true }
                                                 return loop
                                             }, corrected: { _ in correctedNow })
        XCTAssertEqual(result.loops.first?.sources.map(\.reader), ["fr"])
    }

    /// Revue Codex B2 (passage 2) : une page corrigée après son examen perd sa lecture Ovis à la publication.
    func testPublishedScanDropsReadingsCorrectedLater() {
        let loop = String(repeating: "の", count: 100)
        let scan = RepetitionDetector.scan(pageCount: 2, readers: ["ovis", "fr"], ocrReader: "ovis",
                                           read: { page, reader in reader == "ovis" || page == 0 ? loop : nil },
                                           corrected: { _ in false })
        let published = scan.dropping(reader: "ovis", where: { $0 == 0 || $0 == 1 })
        XCTAssertEqual(published.loops.map(\.page), [0])
        XCTAssertEqual(published.loops.first?.sources.map(\.reader), ["fr"])
    }
}

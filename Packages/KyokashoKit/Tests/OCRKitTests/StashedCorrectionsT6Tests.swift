// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
import ReaderCore
@testable import OCRKit

/// Analyse avant candidate 1.5.5 (DeepSeek #2) : une correction mise de côté avant 1.5.5 porte le texte lu brut
/// (forme chinoise) ; la page relue est normalisée par la table T6. La correction doit quand même revenir.
final class StashedCorrectionsT6Tests: XCTestCase {
    func testCorrectionKeptOnRawChineseFormIsAppliedToNormalizedLine() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aside-t6-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let previous = CorrectionAsideStore.shared
        CorrectionAsideStore.shared = CorrectionAsideStore(root: root)
        defer { CorrectionAsideStore.shared = previous }
        try CorrectionAsideStore.shared.keep(pageIndex: 0, engine: "vision",
                                             entries: [KeptCorrection(original: "相对湿度", corrected: "相対湿度（%）")],
                                             documentId: "doc", sourceDocumentId: "ancien")
        let box = NormBox(x: 0, y: 0, w: 1, h: 1)
        let text = JapaneseOCRText.normalize("相对湿度")
        XCTAssertEqual(text, "相対湿度", "prémisse : la table T6 convertit 对")
        var page = OCRPage(engine: "vision", lines: [], durationMs: 1)
        page.lines = [OCRLine(text: text, box: box, charBoxes: CharacterLayout.proportional(text, in: box, vertical: false),
                              measuredCharBoxes: true, vertical: false, confidence: 0.9)]
        let stashed = try XCTUnwrap(StashedCorrections.applied(to: page, documentId: "doc", pageIndex: 0))
        XCTAssertEqual(stashed.page.lines.first?.text, "相対湿度（%）")
        stashed.commit()
        XCTAssertTrue(CorrectionAsideStore.shared.pendingCorrections(documentId: "doc", pageIndex: 0, engine: "vision").isEmpty)
    }

    /// Deux lignes identiques dans la page : la correction revient sur la ligne corrigée, pas sur la première.
    func testCorrectionReturnsToTheSameOneOfTwoIdenticalLines() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aside-s6-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let previous = CorrectionAsideStore.shared
        CorrectionAsideStore.shared = CorrectionAsideStore(root: root)
        defer { CorrectionAsideStore.shared = previous }
        let box = NormBox(x: 0, y: 0, w: 1, h: 1)
        func page(_ texts: [String]) -> OCRPage {
            var page = OCRPage(engine: "vision", lines: [], durationMs: 1)
            page.lines = texts.map {
                OCRLine(text: $0, box: box, charBoxes: CharacterLayout.proportional($0, in: box, vertical: false),
                        measuredCharBoxes: true, vertical: false, confidence: 0.9)
            }
            return page
        }
        func texts(_ kept: [KeptCorrection], on fresh: [String], doc: String) throws -> [String] {
            try CorrectionAsideStore.shared.keep(pageIndex: 0, engine: "vision", entries: kept, documentId: doc, sourceDocumentId: "ancien")
            return try XCTUnwrap(StashedCorrections.applied(to: page(fresh), documentId: doc, pageIndex: 0)).page.lines.map(\.text)
        }
        var old = page(["同上", "床", "同上"])
        old.lines[1] = old.lines[1].acceptingCorrection("床材")
        old.lines[2] = old.lines[2].acceptingCorrection("同上。")
        let kept = StashedCorrections.entries(of: old)
        XCTAssertEqual(kept.map(\.rank), [nil, 1], "texte unique : fichier inchangé")
        XCTAssertEqual(try texts(kept, on: ["同上", "床", "同上"], doc: "a"), ["同上", "床材", "同上。"])
        // La deuxième n'existe plus : la correction n'est pas perdue.
        XCTAssertEqual(try texts(kept, on: ["同上", "床"], doc: "b"), ["同上。", "床材"])
        // Fichier d'avant ce rang : comme avant.
        let former = try JSONDecoder().decode([KeptCorrection].self, from: Data(#"[{"original":"同上","corrected":"同上。"}]"#.utf8))
        XCTAssertEqual(try texts(former, on: ["同上", "同上"], doc: "c"), ["同上。", "同上"])
        // Les deux corrigées différemment.
        old.lines[0] = old.lines[0].acceptingCorrection("同前")
        XCTAssertEqual(try texts(StashedCorrections.entries(of: old), on: ["同上", "床", "同上"], doc: "d"), ["同前", "床材", "同上。"])
    }

    /// Revue R2 du 13/12 : formes brutes, corrections jumelles, et arrêt entre l'enregistrement et le vidage du dossier.
    func testRankIsCountedOnRawTextAndNothingIsLostOrAppliedTwice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aside-s6b-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let previous = CorrectionAsideStore.shared
        let store = CorrectionAsideStore(root: root)
        CorrectionAsideStore.shared = store
        defer { CorrectionAsideStore.shared = previous }
        let box = NormBox(x: 0, y: 0, w: 1, h: 1)
        func page(_ texts: [String]) -> OCRPage {
            var page = OCRPage(engine: "vision", lines: [], durationMs: 1)
            page.lines = texts.map {
                OCRLine(text: $0, box: box, charBoxes: CharacterLayout.proportional($0, in: box, vertical: false),
                        measuredCharBoxes: true, vertical: false, confidence: 0.9)
            }
            return page
        }
        func keep(_ kept: [KeptCorrection], _ doc: String) throws {
            try store.keep(pageIndex: 0, engine: "vision", entries: kept, documentId: doc, sourceDocumentId: "ancien")
        }
        func pending(_ doc: String) -> [KeptCorrection] {
            store.pendingCorrections(documentId: doc, pageIndex: 0, engine: "vision").map(\.entry)
        }
        // Langue automatique : 对 et 対 restent distincts.
        var raw = page(["对", "対", "対"])
        raw.lines[1] = raw.lines[1].acceptingCorrection("対。")
        try keep(StashedCorrections.entries(of: raw), "brut")
        XCTAssertEqual(StashedCorrections.applied(to: page(["对", "対", "対"]), documentId: "brut", pageIndex: 0)?.page.lines.map(\.text), ["对", "対。", "対"])

        // Texte unique (sans rang) : la ligne exacte, pas celle de même forme normalisée placée avant.
        raw = page(["対", "对"])
        raw.lines[1] = raw.lines[1].acceptingCorrection("对。")
        try keep(StashedCorrections.entries(of: raw), "unique")
        XCTAssertEqual(StashedCorrections.applied(to: page(["対", "对"]), documentId: "unique", pageIndex: 0)?.page.lines.map(\.text), ["対", "对。"])

        // Deux corrections jumelles d'un ancien fichier, une seule ligne relue : l'autre attend toujours.
        let twin = KeptCorrection(original: "同上", corrected: "同前")
        try keep([twin, twin], "jumelles")
        let one = try XCTUnwrap(StashedCorrections.applied(to: page(["同上"]), documentId: "jumelles", pageIndex: 0))
        XCTAssertEqual(one.applied, 1)
        one.commit()
        XCTAssertEqual(pending("jumelles"), [twin])
        // La même page repasse (autre ligne corrigée à la main) : la jumelle attend encore.
        XCTAssertNil(StashedCorrections.applied(to: one.page, documentId: "jumelles", pageIndex: 0))
        XCTAssertEqual(pending("jumelles"), [twin])

        // La seconde attend, et attend encore quand la page repasse après une autre correction à la main (revue, passage 4).
        raw = page(["对", "対", "対", "床"])
        for index in 0...1 { raw.lines[index] = raw.lines[index].acceptingCorrection("対。") }
        try keep(StashedCorrections.entries(of: raw), "attente")
        let short = try XCTUnwrap(StashedCorrections.applied(to: page(["対", "床"]), documentId: "attente", pageIndex: 0))
        short.commit()
        XCTAssertEqual(pending("attente").map(\.original), ["対"])
        var edited = short.page
        edited.lines[1] = edited.lines[1].acceptingCorrection("床材")
        XCTAssertNil(StashedCorrections.applied(to: edited, documentId: "attente", pageIndex: 0))
        XCTAssertEqual(pending("attente").map(\.original), ["対"])

        // Correction égale au texte relu (对 corrigé en 対, relu 対) : marquée, mais gardée dans le dossier (passage 5).
        raw = page(["对", "対", "対"])
        raw.lines[0] = raw.lines[0].acceptingCorrection("対")
        raw.lines[1] = raw.lines[1].acceptingCorrection("対。")
        try keep(StashedCorrections.entries(of: raw), "égale")
        let single = try XCTUnwrap(StashedCorrections.applied(to: page(["対"]), documentId: "égale", pageIndex: 0))
        single.commit()
        XCTAssertEqual(single.page.lines.map(\.text), ["対。"])
        XCTAssertEqual(pending("égale").map(\.original), ["对"])
        XCTAssertNil(StashedCorrections.applied(to: single.page, documentId: "égale", pageIndex: 0))
        XCTAssertEqual(pending("égale").map(\.original), ["对"])
        let back = try XCTUnwrap(StashedCorrections.applied(to: page(["对"]), documentId: "égale", pageIndex: 0))
        back.commit()
        XCTAssertEqual(back.page.lines.map(\.text), ["対"])
        XCTAssertEqual(pending("égale"), [])

        // Arrêt avant le vidage : la page déjà corrigée repasse, rien n'est posé ailleurs, l'entrée reste dans le dossier.
        let ranked = KeptCorrection(original: "同上", corrected: "同前", rank: 1)
        try keep([ranked], "rejeu")
        let first = try XCTUnwrap(StashedCorrections.applied(to: page(["同上", "同上"]), documentId: "rejeu", pageIndex: 0))
        XCTAssertEqual(first.page.lines.map(\.text), ["同上", "同前"])
        XCTAssertNil(StashedCorrections.applied(to: first.page, documentId: "rejeu", pageIndex: 0))
        XCTAssertEqual(pending("rejeu"), [ranked])
    }
}

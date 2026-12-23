// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import OCRKit
import XCTest

/// Règle unique de l'OCR retenu (plan de reconstruction de l'OCR, étape 1 ; enquête furigana iPad / Mac du 07/11/2026).
final class OCRSelectionPolicyTests: XCTestCase {
    private let none: (String) -> Bool = { _ in false }

    private func page(_ engine: String, edited: Bool = false) -> OCRPage {
        var line = OCRLine(text: "字", box: NormBox(x: 0, y: 0, w: 1, h: 1), charBoxes: [], measuredCharBoxes: false,
                           vertical: true, confidence: 1)
        line.edited = edited ? true : nil
        return OCRPage(engine: engine, lines: [line], durationMs: 1)
    }

    /// OCR retenu parmi ces lectures, comme le lecteur : recherche dans l'ordre de la règle.
    private func retained(_ pages: [OCRPage], pinned: String? = nil, hasTextLayer: Bool = false) -> String? {
        let found = OCRSelectionPolicy.lookupOrder(pinned: pinned, hasTextLayer: hasTextLayer)
            .compactMap { engine in pages.first { $0.engine == engine } }
        return OCRSelectionPolicy.retained(among: found, choiceOrder: OCRSelectionPolicy.cacheOrder(pinned: pinned, hasTextLayer: hasTextLayer))?.engine
    }

    /// Le cas du manuel transféré : scan, kit absent de l'iPad, lectures NDLOCR et Vision présentes. La lecture NDLOCR est
    /// retenue ; Vision seulement pour une page jamais lue.
    func testPrefersAnExistingNDLOCRReadingEvenWhenItsModelIsMissing() {
        XCTAssertEqual(retained([page(OCREngineID.vision), page(OCREngineID.ndlocr)]), OCREngineID.ndlocr)
        XCTAssertEqual(OCRSelectionPolicy.engineToRead(pinned: nil, hasTextLayer: false, isInstalled: none), OCREngineID.vision)
    }

    /// PLAN-KITS-OCR-001 : un livre lu avant les kits, par n'importe quel moteur, garde sa lecture.
    func testEveryOlderReadingStaysUsable() {
        for engine in [OCREngineID.vision, OCREngineID.glmocr, OCREngineID.ppocr5, OCREngineID.ndlocr] {
            XCTAssertEqual(retained([page(engine)]), engine)
            XCTAssertEqual(retained([page(engine, edited: true), page(OCREngineID.ndlocr)]), engine, "correction gardée devant le kit")
        }
        // Texte du PDF refusé par le livre : jamais pris seul, sauf corrigé à la main.
        XCTAssertNil(retained([page(OCREngineID.pdfText)]))
        XCTAssertEqual(retained([page(OCREngineID.pdfText, edited: true), page(OCREngineID.ndlocr)]), OCREngineID.pdfText)
        XCTAssertEqual(retained([page(OCREngineID.ndlocr), page(OCREngineID.pdfText)], hasTextLayer: true), OCREngineID.pdfText)
    }

    /// D7 (revue Codex de d87e048, R3) et F4 (07/11/2026) : la version corrigée passe d'abord, même face au moteur retenu.
    func testCorrectedReadingComesFirst() {
        XCTAssertEqual(retained([page(OCREngineID.ndlocr), page(OCREngineID.vision, edited: true)]), OCREngineID.vision)
        XCTAssertEqual(retained([page(OCREngineID.ndlocr), page(OCREngineID.vision, edited: true)], pinned: OCREngineID.ndlocr), OCREngineID.vision)
        // Plusieurs versions corrigées : moteur retenu, sinon ordre de la règle.
        let both = [page(OCREngineID.ndlocr, edited: true), page(OCREngineID.vision, edited: true)]
        XCTAssertEqual(retained(both), OCREngineID.ndlocr)
        XCTAssertEqual(retained(both, pinned: OCREngineID.vision), OCREngineID.vision)
        XCTAssertNil(OCRSelectionPolicy.retained(among: [], choiceOrder: [OCREngineID.ndlocr]))
        XCTAssertFalse(OCRSelectionPolicy.isCorrected(page(OCREngineID.vision)))
    }

    /// Sans correction, « Relire avec le kit » reste seul pour la page : une autre lecture n'est pas prise à sa place.
    func testPinnedEngineStaysAlone() {
        XCTAssertNil(retained([page(OCREngineID.vision)], pinned: OCREngineID.ndlocr))
        XCTAssertEqual(OCRSelectionPolicy.cacheOrder(pinned: OCREngineID.ndlocr, hasTextLayer: true), [OCREngineID.ndlocr])
        XCTAssertEqual(OCRSelectionPolicy.lookupOrder(pinned: OCREngineID.vision, hasTextLayer: false),
                       ["vision", "pdfText", "ndlocr", "ppocr5", "glmocr"])
        XCTAssertEqual(OCRSelectionPolicy.engineToRead(pinned: OCREngineID.vision, hasTextLayer: true, isInstalled: { _ in true }), OCREngineID.vision)
    }

    func testOrderIsTextLayerThenNDLOCRPPOCRGLMVision() {
        XCTAssertEqual(OCRSelectionPolicy.cacheOrder(pinned: nil, hasTextLayer: true), ["pdfText", "ndlocr", "ppocr5", "glmocr", "vision"])
        XCTAssertEqual(OCRSelectionPolicy.cacheOrder(pinned: nil, hasTextLayer: false), ["ndlocr", "ppocr5", "glmocr", "vision"])
    }

    func testReadsWithTheKitThenWhatIsLeftOfIt() {
        func engine(_ hasTextLayer: Bool, _ installed: @escaping (String) -> Bool) -> String {
            OCRSelectionPolicy.engineToRead(pinned: nil, hasTextLayer: hasTextLayer, isInstalled: installed)
        }
        XCTAssertEqual(engine(false) { _ in true }, OCREngineID.ndlocr)
        XCTAssertEqual(engine(false) { $0 == OCREngineID.ppocr5 }, OCREngineID.ppocr5)
        XCTAssertEqual(engine(true) { _ in true }, OCREngineID.pdfText)
        // GLM-OCR n'est plus jamais pris pour une nouvelle lecture.
        XCTAssertEqual(engine(false) { $0 == OCREngineID.glmocr }, OCREngineID.vision)
    }
}

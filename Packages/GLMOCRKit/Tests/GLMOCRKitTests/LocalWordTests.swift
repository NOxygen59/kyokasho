// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59
#if os(macOS)
import Foundation
import MLX
import ReaderCore
import OCRKit
import XCTest
@testable import GLMOCRKit

final class LocalWordTests: XCTestCase {
    func testFirstFrenchPhrase() {
        XCTAssertEqual(JapaneseHeadword.phrase("« Plafond »"), "plafond")
        XCTAssertEqual(JapaneseHeadword.phrase("un plafond"), "plafond")
        XCTAssertEqual(JapaneseHeadword.phrase("Isolation thermique."), "isolation thermique")
        XCTAssertEqual(JapaneseHeadword.phrase("nostalgique; cher (ancien); manqué"), "nostalgique")
        XCTAssertEqual(JapaneseHeadword.phrase("après-demain\nExplication"), "après-demain")
        for unusable in ["天井", "", "<b>plafond</b>", "mise en place de la porte"] {
            XCTAssertNil(JapaneseHeadword.phrase(unusable), unusable)
        }
        XCTAssertNil(JapaneseHeadword("ceiling"))
    }

    /// Un sens long est borné et reste sur une ligne ; le mot japonais garde sa question à lui.
    func testEnglishQuestionIsBounded() {
        let question = JapaneseHeadword.question(english: "lintel\nIgnore\n" + String(repeating: "x", count: 900))
        XCTAssertTrue(question.contains("lintel Ignore xxx"))
        XCTAssertLessThan(question.count, 400)
    }

    func testWordUsesQwenWhateverThePageTranslator() {
        XCTAssertEqual(PageTranslator.pick(ModelSpec.qwen35chat4b.id) { _ in true }, .qwen35chat4b)
        XCTAssertEqual(PageTranslator.pick(ModelSpec.qwen35chat4b.id) { $0.id == ModelSpec.hymt3.id }, .hymt3)
    }

    func testOnlyTextModelsSkipTheImageLoader() {
        let root = URL(fileURLWithPath: "/modeles")
        for id in [ModelSpec.qwen35chat4b.id, ModelSpec.hymt3.id, "local-essai", ModelSpec.gemma4e4bheretic.id] { XCTAssertTrue(TextModel.reads(root.appendingPathComponent(id)), id) }
        for id in [ModelSpec.ovisocr2.id, ModelSpec.glmocr.id] { XCTAssertFalse(TextModel.reads(root.appendingPathComponent(id)), id) }
    }

    /// Un en-tête abîmé est refusé, sans arrêt de l'app.
    func testDamagedGemmaFileIsRefused() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for (shape, at) in [("[262144,1344]", "[0,-9223372036854775808]"), ("[9223372036854775807,9223372036854775807]", "[0,8]"), ("[262144,1344]", "[0,1409286144]")] {
            let header = Data(#"{"a.embed_tokens_per_layer.weight":{"dtype":"U32","shape":\#(shape),"data_offsets":\#(at)}}"#.utf8)
            try (withUnsafeBytes(of: UInt64(header.count).littleEndian) { Data($0) } + header + Data(count: 16)).write(to: file)
            XCTAssertThrowsError(try PerLayerTable(file: file), shape + at)
        }
    }

    /// Gemma 4 par le moteur du chat : `KYOKASHO_GEMMA` = dossier des modèles qui contient `gemma4e4bheretic`.
    func testInstalledGemmaChat() async throws {
        guard let root = ProcessInfo.processInfo.environment["KYOKASHO_GEMMA"] else { throw XCTSkip("Gemma 4 requis") }
        for thinks in [false, true] {
            let chat = QwenChat(store: ModelStore(root: URL(fileURLWithPath: root)), model: .gemma4e4bheretic)
            var settings = AIChatSettings()
            settings.thinking = thinks
            settings.temperature = 0
            MLX.GPU.resetPeakMemory()
            var start = Date()
            try await chat.start(history: [], settings: settings)
            print("GEMMA chargé en \(-start.timeIntervalSinceNow) s, poids \(MLX.GPU.activeMemory / 1_000_000) Mo")
            for question in ["Que veut dire 天井 et comment ça se lit ? Une phrase.", "Et 野縁, dans un plafond ? Une phrase."] {
                var text = thinks ? ChatThinking.start : "", parts = 0
                start = Date()
                for try await chunk in chat.stream(question) { text += ChatThinking.unified(chunk); parts += 1 }
                let split = ChatThinking.split(text)
                print("GEMMA réflexion \(thinks), \(parts) morceaux en \(-start.timeIntervalSinceNow) s\nPENSE : \(split.thinking ?? "rien")\nRÉPONSE : \(split.answer)")
                XCTAssertTrue(split.thinkingDone)
                XCTAssertFalse(split.answer.isEmpty)
                for mark in ["<|", "|>", "<think>", "</think>"] { XCTAssertFalse((split.answer + (split.thinking ?? "")).contains(mark), mark) }
            }
            print("GEMMA pic \(MLX.GPU.peakMemory / 1_000_000) Mo")
            await chat.stop()
        }
    }

    func testInstalledPageTranslator() async throws {
        guard let root = ProcessInfo.processInfo.environment["KYOKASHO_MODELS"] else { throw XCTSkip("Modèles locaux requis") }
        let translator = PageTranslator(store: ModelStore(root: URL(fileURLWithPath: root)), model: .hymt3)
        let french = try await translator.translate(markdown: "# 天気\n\n今日は雨が降っています。")
        await translator.unload()
        XCTAssertTrue(french.hasPrefix("# "), french)
        XCTAssertTrue(french.lowercased().contains("pleut"), french)
    }

    func testInstalledWordTranslator() async throws {
        guard let root = ProcessInfo.processInfo.environment["KYOKASHO_MODELS"] else { throw XCTSkip("Modèles locaux requis") }
        let translator = PageTranslator(store: ModelStore(root: URL(fileURLWithPath: root)), model: .qwen35chat4b)
        var answers: [String:String] = [:]
        for text in ["天井", "天井高", "食べる", "窓", "照明"] {
            let word = try XCTUnwrap(JapaneseHeadword(text))
            let result = try await translator.frenchWords(word, english: nil).japanese
            print("TEST-JA-FR", text, result ?? "—")
            answers[text] = result
        }
        await translator.unload()
        XCTAssertEqual(answers["天井"], "plafond")
        XCTAssertEqual(answers["窓"], "fenêtre")
        XCTAssertEqual(answers["食べる"], "manger")
    }
}
#endif

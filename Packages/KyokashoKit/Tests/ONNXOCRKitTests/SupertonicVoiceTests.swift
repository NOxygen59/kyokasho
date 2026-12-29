// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
import OCRKit
@testable import ONNXOCRKit

/// Voix Supertonic 3 (PLAN-VOIX-001, option B) : découpage et préparation du texte toujours ; synthèse réelle seulement
/// si `KYOKASHO_MODELS` contient `supertonic/` (le modèle n'est jamais dans le dépôt).
final class SupertonicVoiceTests: XCTestCase {
    func testPiecesOneSentenceEachAndNeverTooLong() {
        XCTAssertEqual(SupertonicVoice.pieces("Bonjour. Ça va ? Oui !\n\n**Note** : fin"),
                       ["Bonjour.", "Ça va ?", "Oui !", "**Note** : fin"])
        XCTAssertEqual(SupertonicVoice.pieces("日本語です。次の文。"), ["日本語です。", "次の文。"])
        XCTAssertEqual(SupertonicVoice.pieces("1.5 litre"), ["1.5 litre"])          // pas de coupure sans espace après le point
        XCTAssertEqual(SupertonicVoice.pieces("  \n --- \n"), [])                      // rien à dire
        // Texte immense sans ponctuation ni espace (avis Codex) : morceaux plafonnés.
        let long = SupertonicVoice.pieces(String(repeating: "あ", count: 700), maxLength: 300)
        XCTAssertEqual(long.map(\.count), [300, 300, 100])
        let words = SupertonicVoice.pieces(Array(repeating: "mot", count: 200).joined(separator: " "), maxLength: 50)
        XCTAssertTrue(words.allSatisfy { $0.count <= 50 } && words.joined(separator: " ").split(separator: " ").count == 200)
    }

    func testPrepareLikeOriginal() {
        XCTAssertEqual(SupertonicVoice.prepare("**Bonjour** — le  monde 😀", language: "fr"), "<fr>Bonjour - le monde.</fr>")
        // Espace avant « ! » retirée, comme le code d'origine (le modèle a appris ainsi).
        XCTAssertEqual(SupertonicVoice.prepare("Déjà fini !", language: "fr"),
                       "<fr>\("Déjà fini!".decomposedStringWithCompatibilityMapping)</fr>")
    }

    func testSpecMatchesPinnedDownload() {
        let spec = ModelSpec.supertonic
        XCTAssertEqual(spec.totalSize, 401_276_744)
        XCTAssertEqual(spec.files.count, 16)
        XCTAssertTrue(spec.files.allSatisfy { $0.sha256?.count == 64 && $0.url.absoluteString.contains("3cadd1ee6394adea") })
        XCTAssertEqual(Set(SupertonicVoice.styles.map { "voice-\($0).json" }).subtracting(spec.files.map(\.name)), [])
    }

    func testRealSynthesis() throws {
        guard let path = ProcessInfo.processInfo.environment["KYOKASHO_MODELS"] else { throw XCTSkip("KYOKASHO_MODELS non défini") }
        let store = ModelStore(root: URL(fileURLWithPath: path))
        guard store.isInstalled(.supertonic) else { throw XCTSkip("Supertonic absent") }
        let voice = try SupertonicVoice(directory: store.directory(.supertonic), style: "F1")
        let samples = try voice.speak("Bonjour, voici la voix du chat.")
        let seconds = Double(samples.count) / Double(voice.sampleRate)
        XCTAssertTrue((1...6).contains(seconds), "\(seconds) s")
        XCTAssertGreaterThan(samples.map(abs).max() ?? 0, 0.05)                   // pas du silence
        XCTAssertThrowsError(try SupertonicVoice(directory: store.directory(.supertonic), style: "X9"))
    }
}

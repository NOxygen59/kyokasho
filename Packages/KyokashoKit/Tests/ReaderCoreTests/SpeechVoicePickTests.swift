// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import ReaderCore

final class SpeechVoicePickTests: XCTestCase {
    private let compact = SpeechVoicePick.Voice(id: "c", name: "Thomas", language: "fr-FR", quality: 1)
    private let enhanced = SpeechVoicePick.Voice(id: "e", name: "Amélie", language: "fr-CA", quality: 2)
    private let enhancedFR = SpeechVoicePick.Voice(id: "f", name: "Thomas", language: "fr-FR", quality: 2)
    private let english = SpeechVoicePick.Voice(id: "en", name: "Ava", language: "en-US", quality: 3)

    func testBestQualityWinsThenExactRegion() {
        XCTAssertEqual(SpeechVoicePick.choose([compact, enhanced, english], language: "fr-FR", saved: nil), enhanced)
        XCTAssertEqual(SpeechVoicePick.choose([compact, enhanced, enhancedFR], language: "fr-FR", saved: nil), enhancedFR)
    }

    func testSavedVoiceKeptOnlyIfStillInstalledAndSameLanguage() {
        XCTAssertEqual(SpeechVoicePick.choose([compact, enhanced], language: "fr-FR", saved: "c"), compact)
        XCTAssertEqual(SpeechVoicePick.choose([compact, enhanced], language: "fr-FR", saved: "supprimée"), enhanced)
        XCTAssertEqual(SpeechVoicePick.choose([compact, english], language: "fr-FR", saved: "en"), compact)
    }

    func testNoVoiceOfLanguage() {
        XCTAssertNil(SpeechVoicePick.choose([english], language: "fr-FR", saved: nil))
        XCTAssertEqual(SpeechVoicePick.candidates([english, compact], language: "fr"), [compact])
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import Combine

/// Lecture à voix haute des réponses du chat, observable par l'écran.
///
/// `AVSpeechSynthesizer.isSpeaking` n'est pas observé par SwiftUI : l'icône du bouton ne changeait jamais
/// (recette iPad 1.8.1, 18/12/2026). Les rappels du synthétiseur tiennent `speakingText` à jour ; seul l'énoncé
/// en cours peut l'effacer, sinon l'arrêt d'une ancienne lecture effacerait celle qui vient de commencer.
@MainActor
final class ChatSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = ChatSpeech()

    /// Texte en cours de lecture ; `nil` quand rien n'est lu.
    @Published private(set) var speakingText: String?
    private let synthesizer = AVSpeechSynthesizer()
    private var current: ObjectIdentifier?

    override private init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Même texte en cours : arrête. Sinon : arrête ce qui est lu et lit ce texte.
    func toggle(_ text: String, language: String = "fr-FR") {
        let same = speakingText == text
        if synthesizer.isSpeaking || speakingText != nil {
            current = nil
            speakingText = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        guard !same else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        current = ObjectIdentifier(utterance)
        speakingText = text
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(ObjectIdentifier(utterance))
    }

    private nonisolated func ended(_ id: ObjectIdentifier) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.current == id else { return }
                self.current = nil
                self.speakingText = nil
            }
        }
    }
}

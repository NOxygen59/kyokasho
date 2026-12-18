// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import Combine

/// Lecture à voix haute des réponses du chat, observable par l'écran.
///
/// `AVSpeechSynthesizer.isSpeaking` n'est pas observé par SwiftUI : l'icône du bouton ne changeait jamais
/// (recette iPad 1.8.1, 18/12/2026). `speakingKey` n'est publié qu'au **début réel** de la voix (`didStart`) : une voix
/// qui échoue sans rappel (vu au simulateur, voix absente) ne laisse pas un carré « Arrêter » affiché pour rien
/// (revue Codex). Seul l'énoncé en cours, comparé par identité d'objet, peut changer l'état : l'arrêt d'une ancienne
/// lecture n'efface pas celle qui commence. La clé désigne une réponse précise, pas son texte : deux réponses
/// identiques n'affichent pas toutes les deux le carré.
@MainActor
final class ChatSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = ChatSpeech()

    /// Réponse en cours de lecture (clé donnée par l'écran) ; `nil` quand aucune voix ne parle.
    @Published private(set) var speakingKey: String?
    private let synthesizer = AVSpeechSynthesizer()
    /// Énoncé demandé et sa réponse, gardés dès l'appui : un second appui avant le début de la voix l'annule.
    private var current: (utterance: AVSpeechUtterance, key: String)?

    override private init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Même réponse demandée ou lue : arrête. Sinon : arrête ce qui est lu et lit cette réponse.
    func toggle(_ text: String, key: String, language: String = "fr-FR") {
        let same = current?.key == key
        if current != nil || synthesizer.isSpeaking {
            current = nil
            speakingKey = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        guard !same else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        current = (utterance, key)
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let current = self.current, current.utterance === utterance else { return }
                self.speakingKey = current.key
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    private nonisolated func ended(_ utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.current?.utterance === utterance else { return }
                self.current = nil
                self.speakingKey = nil
            }
        }
    }
}

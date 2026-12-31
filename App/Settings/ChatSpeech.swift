// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import Combine
import OCRKit
import ONNXOCRKit
import ReaderCore
import SwiftUI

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
    /// Réponse lue par la voix de l'app (Supertonic 3), de l'appui à la fin.
    private var appKey: String?

    override private init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Même réponse demandée ou lue : arrête. Sinon : arrête ce qui est lu et lit cette réponse.
    func toggle(_ text: String, key: String, language: String = "fr-FR") {
        let same = current?.key == key || appKey == key
        silence()
        guard !same else { return }
        // Voix de l'app choisie et installée : elle lit ; si elle refuse avant le premier son (modèle IA au travail,
        // mémoire, modèle abîmé), la voix d'iPadOS prend le relais.
        if let style = Self.appStyle(), language.hasPrefix("fr") {
            appKey = key
            SupertonicSpeaker.shared.speak(text, style: style, onStart: { [weak self] in
                if self?.appKey == key { self?.speakingKey = key }
            }, onEnd: { [weak self] fallback in
                guard let self, self.appKey == key else { return }
                self.appKey = nil
                self.speakingKey = nil
                if fallback { self.speakWithSystem(text, key: key, language: language) }
            })
            return
        }
        speakWithSystem(text, key: key, language: language)
    }

    /// Écrans affichés, et le début des clés de leurs lectures.
    private var screens: [UUID: String] = [:]

    fileprivate func appeared(_ screen: UUID, prefix: String) { screens[screen] = prefix }

    /// Écran fermé (choix de NOxygen59, 31/12/2026) : sa lecture s'arrête, même avant son premier son. Celle d'un autre écran continue.
    fileprivate func disappeared(_ screen: UUID, prefix: String) {
        screens[screen] = nil
        // Un panneau changé de côté ou détaché part d'un endroit et revient à l'autre : le temps de voir s'il revient.
        // shortcut: un chat fermé puis rouvert dans ce délai garde sa voix, son bouton « arrêter » affiché. À séparer si c'est gênant.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            if !screens.values.contains(prefix), let key = current?.key ?? appKey, key.hasPrefix(prefix) { silence() }
        }
    }

    private func silence() {
        if current != nil || synthesizer.isSpeaking {
            current = nil
            speakingKey = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        if appKey != nil {
            appKey = nil
            speakingKey = nil
            SupertonicSpeaker.shared.stop()
        }
    }

    private func speakWithSystem(_ text: String, key: String, language: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(language: language)
        current = (utterance, key)
        synthesizer.speak(utterance)
    }

    /// Voix choisie dans les réglages du chat (identifiant iPadOS, ou `appVoicePrefix` + style Supertonic) ; vide ou
    /// absent : la meilleure installée.
    static let voiceKey = "chat.voice"
    static let appVoicePrefix = "supertonic."

    /// Voix de l'app installées (`supertonic.F1`…), vides si le modèle n'est pas téléchargé.
    static func appVoices() -> [String] {
        ModelStore.shared.isInstalled(.supertonic) ? SupertonicVoice.styles.map { appVoicePrefix + $0 } : []
    }

    /// Style Supertonic choisi, s'il est installé ; sinon `nil` (voix d'iPadOS).
    static func appStyle() -> String? {
        guard let saved = UserDefaults.standard.string(forKey: voiceKey), appVoices().contains(saved) else { return nil }
        return String(saved.dropFirst(appVoicePrefix.count))
    }

    /// Voix françaises installées, de la meilleure à la moins bonne (PLAN-VOIX-001, option A).
    static func installedVoices(language: String = "fr-FR") -> [SpeechVoicePick.Voice] {
        SpeechVoicePick.candidates(AVSpeechSynthesisVoice.speechVoices().map {
            SpeechVoicePick.Voice(id: $0.identifier, name: $0.name, language: $0.language, quality: $0.quality.rawValue)
        }, language: language)
    }

    /// Voix gardée si elle est encore là, sinon la meilleure installée ; `nil` laisse iPadOS choisir.
    static func voice(language: String) -> AVSpeechSynthesisVoice? {
        let saved = UserDefaults.standard.string(forKey: voiceKey).flatMap { $0.isEmpty ? nil : $0 }
        guard let pick = SpeechVoicePick.choose(installedVoices(language: language), language: language, saved: saved) else {
            return AVSpeechSynthesisVoice(language: language)
        }
        return AVSpeechSynthesisVoice(identifier: pick.id)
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

extension View {
    /// Fermer cet écran arrête sa lecture à voix haute. `prefix` : le début de ses clés.
    func stopsSpeechOnClose(_ prefix: String) -> some View { modifier(SpeechScreen(prefix: prefix)) }
}

private struct SpeechScreen: ViewModifier {
    let prefix: String
    @State private var screen = UUID()

    func body(content: Content) -> some View {
        content.onAppear { ChatSpeech.shared.appeared(screen, prefix: prefix) }
            .onDisappear { ChatSpeech.shared.disappeared(screen, prefix: prefix) }
    }
}

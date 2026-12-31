# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Chat : le bouton de lecture à voix haute devient un carré « Arrêter » pendant la lecture, puis revient.

Recette iPad 1.8.1 (18/12/2026) : l'icône lisait `AVSpeechSynthesizer.isSpeaking`, que SwiftUI n'observe pas ;
elle ne changeait jamais. `ChatSpeech` publie la réponse lue au début réel de la voix, effacée à la fin ou à l'arrêt."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ChatSpeechButtonTests(unittest.TestCase):
    def setUp(self):
        self.speech = (ROOT / "App/Settings/ChatSpeech.swift").read_text(encoding="utf-8")
        self.view = (ROOT / "App/Settings/AIModelViews.swift").read_text(encoding="utf-8")

    def test_state_follows_synthesizer_callbacks(self):
        self.assertIn("@Published private(set) var speakingKey", self.speech)
        self.assertIn("synthesizer.delegate = self", self.speech)
        for callback in ("didStart utterance", "didFinish utterance", "didCancel utterance"):
            self.assertIn(callback, self.speech)
        # Seul l'énoncé en cours efface l'état : l'arrêt d'une ancienne lecture n'éteint pas la nouvelle.
        self.assertIn("guard self.current?.utterance === utterance", self.speech)
        # Carré publié seulement au début réel de la voix : une voix qui échoue sans rappel ne bloque pas l'icône.
        start = self.speech.split("didStart utterance", 1)[1].split("nonisolated func", 1)[0]
        self.assertIn("self.speakingKey = current.key", start)
        toggle = self.speech.split("func toggle", 1)[1].split("nonisolated func", 1)[0]
        # Voix de l'app (PLAN-VOIX-001 option B) : carré seulement dans `onStart`, appelé au premier son réel.
        app_start = "onStart: { [weak self] in\n                if self?.appKey == key { self?.speakingKey = key }"
        self.assertIn(app_start, toggle)
        self.assertNotIn("speakingKey = key", toggle.replace(app_start, ""))
        app = (ROOT / "App/Settings/SupertonicSpeaker.swift").read_text(encoding="utf-8")
        self.assertIn("if said == 0 { player.play(); onStart() }", app)   # onStart seulement après le premier son
        # Relecture finale 1.8.3 (Codex) : moteur gardé avant d'activer la session, pour que `teardown` la rende si
        # `engine.start()` échoue.
        self.assertLess(app.index("self.engine = engine"), app.index("setActive(true)"))
        self.assertEqual(app.count("self.engine = engine"), 1)

    def test_button_observes_speech_and_shows_stop_square(self):
        self.assertIn("@ObservedObject private var speech = ChatSpeech.shared", self.view)
        self.assertIn('reading ? "stop.fill" : "speaker.wave.2"', self.view)
        # Clé par réponse, pas par texte : deux réponses identiques n'affichent pas toutes les deux le carré.
        self.assertIn("speech.speakingKey == speechKey(index)", self.view)
        self.assertIn('reading ? Text("Arrêter la lecture") : Text("Lire à voix haute")', self.view)
        self.assertNotIn("Self.speaker.isSpeaking", self.view)

    def test_closing_a_screen_stops_its_voice(self):
        """Choix de NOxygen59 (31/12/2026) : chat ou traducteur fermé, la voix s'arrête. Chaque écran n'arrête que la sienne."""
        closed = self.speech.split("func disappeared(", 1)[1].split("\n    }\n", 1)[0]
        # Panneau du chat passé à gauche ou détaché : l'ancien écran part, le nouveau est déjà là, la voix continue (relecture Codex).
        self.assertIn("!screens.values.contains(prefix)", closed)
        self.assertIn("asyncAfter", closed)
        # Demandée mais pas encore entendue : arrêtée aussi, donc jamais d'après `speakingKey`.
        self.assertIn("current?.key ?? appKey, key.hasPrefix(prefix)", closed)
        self.assertNotIn("speakingKey", closed)
        silence = self.speech.split("private func silence() {", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("synthesizer.stopSpeaking(at: .immediate)", silence)
        self.assertIn("SupertonicSpeaker.shared.stop()", silence)
        # Les trois écrans qui font parler l'app.
        self.assertIn(".stopsSpeechOnClose(speechOwner)", self.view)
        self.assertIn('"\\(speechOwner)\\(selectedConversation', self.view)
        for path, key in (("App/Study/TranslatorView.swift", "Self.speechKey"), ("App/Settings/AIChatSettingsView.swift", '"essai-voix"')):
            self.assertIn(f".stopsSpeechOnClose({key})", (ROOT / path).read_text(encoding="utf-8"), path)



class ChatVoiceChoiceTests(unittest.TestCase):
    """PLAN-VOIX-001, option A (NOxygen59, 18/12/2026) : meilleure voix française installée, choix et essai dans les
    réglages du chat, et où télécharger une voix « Améliorée »."""

    def test_speech_uses_chosen_or_best_installed_voice(self):
        speech = (ROOT / "App/Settings/ChatSpeech.swift").read_text(encoding="utf-8")
        self.assertIn("utterance.voice = Self.voice(language: language)", speech)
        self.assertIn("SpeechVoicePick.choose(installedVoices(language: language)", speech)

    def test_settings_offer_voice_picker_test_and_download_hint(self):
        view = (ROOT / "App/Settings/AIChatSettingsView.swift").read_text(encoding="utf-8")
        self.assertIn("@AppStorage(ChatSpeech.voiceKey)", view)
        self.assertIn('Text("Automatique : la meilleure installée").tag("")', view)
        self.assertIn('speech.toggle(sample, key: "essai-voix")', view)
        self.assertIn("Contenu énoncé › Voix › Français", view)
        self.assertIn("voices.contains { $0.id == voiceID } || appVoices.contains(voiceID) ? voiceID : \"\"", view)


if __name__ == "__main__":
    unittest.main()

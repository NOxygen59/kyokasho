# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Chat : le bouton de lecture à voix haute devient un carré « Arrêter » pendant la lecture, puis revient.

Recette iPad 1.8.1 (18/12/2026) : l'icône lisait `AVSpeechSynthesizer.isSpeaking`, que SwiftUI n'observe pas ;
elle ne changeait jamais. `ChatSpeech` publie le texte lu, tenu à jour par les rappels du synthétiseur."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ChatSpeechButtonTests(unittest.TestCase):
    def setUp(self):
        self.speech = (ROOT / "App/Settings/ChatSpeech.swift").read_text(encoding="utf-8")
        self.view = (ROOT / "App/Settings/AIModelViews.swift").read_text(encoding="utf-8")

    def test_state_follows_synthesizer_callbacks(self):
        self.assertIn("@Published private(set) var speakingText", self.speech)
        self.assertIn("synthesizer.delegate = self", self.speech)
        for callback in ("didFinish utterance", "didCancel utterance"):
            self.assertIn(callback, self.speech)
        # Seul l'énoncé en cours efface l'état : l'arrêt d'une ancienne lecture n'éteint pas la nouvelle.
        self.assertIn("guard self.current == id", self.speech)

    def test_button_observes_speech_and_shows_stop_square(self):
        self.assertIn("@ObservedObject private var speech = ChatSpeech.shared", self.view)
        self.assertIn('reading ? "stop.fill" : "speaker.wave.2"', self.view)
        self.assertIn('reading ? "Arrêter la lecture" : "Lire à voix haute"', self.view)
        self.assertNotIn("Self.speaker.isSpeaking", self.view)


if __name__ == "__main__":
    unittest.main()

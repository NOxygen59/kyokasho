# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-FENETRES-APP-001 E2 : chat de l'accueil dans une fenêtre de l'app. Remplace le contrôle de la recette 1.5.5
(10.3) : la feuille iOS fermée d'un toucher à côté empêchait ensuite d'ouvrir le livre ; il n'y a plus de feuille."""
import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"
LIBRARY = (APP / "Library/LibraryView.swift").read_text(encoding="utf-8")
LAYER = (APP / "Library/ChatWindow.swift").read_text(encoding="utf-8")
VIEW = (APP / "Settings/AIModelViews.swift").read_text(encoding="utf-8")
CHAT = VIEW[VIEW.index("struct QwenChatView: View {"):VIEW.index("/// Feuille de partage d'iOS")]


class ChatWindowWiringTests(unittest.TestCase):
    def test_home_chat_is_never_an_ios_sheet(self):
        for path in APP.rglob("*.swift"):
            self.assertNotRegex(path.read_text(encoding="utf-8"),
                                r"\.(sheet|fullScreenCover)\([^{]*\{[^{}]*\{? *QwenChatView", path.name)
        self.assertIn(".modifier(ChatWindowLayer())", LIBRARY)
        self.assertNotIn("\\.dismiss", CHAT)

    def test_window_closes_when_a_book_opens_or_the_chat_is_not_allowed(self):
        self.assertIn("guard ownerUnlocked, model.openDocumentId == nil else { return nil }", LAYER)
        self.assertIn("$0.id == window.documentId && $0.capabilities.chat", LAYER)
        self.assertIn(".onChange(of: document?.id) { if $0 == nil { window.documentId = nil } }", LAYER)

    def test_cited_page_waits_for_the_ai_to_stop(self):
        opening = LAYER[LAYER.index("private func open("):]
        steps = ["window.documentId = nil", "await QwenChatView.stopped()", "guard model.openRequestSerial == serial",
                 "model.latestReadingPage[document.id] = page", "model.openDocumentId = document.id"]
        self.assertEqual(sorted(steps, key=opening.index), steps)
        self.assertIn("Self.stopping = Task { await previous?.value; await chat.stop() }", CHAT)

    def test_ai_loads_only_when_needed(self):
        opening = re.search(r"        \.task \{\n.*?\n        \}\n", CHAT, re.S).group(0)
        self.assertNotIn("startSelectedModel", opening)
        self.assertNotIn("prepareModel", opening)
        self.assertIn(".onChange(of: fieldFocused) { if $0 { prepareModel() } }", CHAT)
        self.assertIn("guard ready else { sendWhenReady = true; prepareModel(); return }", CHAT)
        self.assertIn("guard ready || loading || fieldFocused else { return }", CHAT)

    def test_settings_stay_inside_the_window(self):
        self.assertNotIn(".sheet(isPresented: $showSettings", CHAT)
        self.assertIn("showSettings = false; applySettingsIfChanged()", CHAT)


if __name__ == "__main__":
    unittest.main()

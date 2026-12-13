# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-FENETRES-APP-001 E1 : le chat ne touche plus aux fichiers lui-même (comportement éprouvé en Swift :
ChatLibraryTests)."""
import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"
VIEW = (APP / "Settings/AIModelViews.swift").read_text(encoding="utf-8")


def function(name):
    return re.search(r"    private func " + re.escape(name) + r"\(.*?\n    \}\n", VIEW, re.S).group(0)


class ChatLibraryWiringTests(unittest.TestCase):
    def test_only_the_library_touches_conversation_files(self):
        for path in APP.rglob("*.swift"):
            text = path.read_text(encoding="utf-8")
            if path.name != "ChatLibraryShared.swift":
                self.assertNotIn("Kyokasho/Chats", text, path.name)
            self.assertNotRegex(text, r'"(book-|qwen)[^"]*\.json"', path.name)
        self.assertNotIn("@State private var conversations", VIEW)
        self.assertEqual(VIEW.count("library.setMessages("), 1)

    def test_idle_screen_writes_nothing_and_follows_the_shared_copy(self):
        self.assertIn("guard messages != synced || library.unsaved.contains(key)", function("save"))
        self.assertIn("guard answering == nil, selectedConversation != nil, messages == synced else { return }", function("adopt"))
        self.assertIn(".onChange(of: stored) { _ in adopt() }", VIEW)

    def test_one_answer_at_a_time_and_always_released(self):
        send = function("send")
        self.assertLess(send.index("guard library.beginAnswer(conversation) else { return }"), send.index('draft = ""'))
        self.assertLess(send.index("adopt()"), send.index("let conversation = selectedConversation"))
        self.assertTrue(re.search(r"answering = nil\n +save\(\)\n +library\.endAnswer\(conversation\)\n        \}\n    \}\n$", send))
        self.assertIn("if answering == nil { messages = synced }", function("regenerate"))

    def test_failures_are_reported(self):
        shared = (APP / "Settings/ChatLibraryShared.swift").read_text(encoding="utf-8")
        for step in ("chat_conversations_lecture", "chat_conversations_ecriture"):
            self.assertIn(f'Diagnostics.failure("{step}", zone: .chat, error: error, documentId: key.documentId)', shared)
        delete = function("deleteConversations")
        self.assertEqual(delete.count("journey.succeed("), 1)
        self.assertEqual(delete.count('journey.fail("chat_suppression_ecriture", error)'), 1)
        self.assertIn("if library.unsaved.contains(key) {", VIEW)


if __name__ == "__main__":
    unittest.main()

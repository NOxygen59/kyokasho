# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-25 : le chat ne suit plus chaque mot écrit, et une réponse sur un livre a de la place (NOxygen59, 12/12/2026)."""
import unittest
from pathlib import Path

VIEW = (Path(__file__).resolve().parents[1] / "App/Settings/AIModelViews.swift").read_text(encoding="utf-8")


class ChatScrollRoom(unittest.TestCase):
    def test_scroll_follows_new_messages_only(self):
        self.assertIn(".onChange(of: messages.count) { count in", VIEW)
        self.assertNotIn(".onChange(of: messages) {", VIEW)
        self.assertIn(".onChange(of: selectedConversation) { _ in", VIEW)

    def test_book_answers_get_at_least_2048_tokens(self):
        self.assertIn("if document != nil { settings.maxTokens = max(settings.maxTokens, 2048) }", VIEW)


if __name__ == "__main__":
    unittest.main()

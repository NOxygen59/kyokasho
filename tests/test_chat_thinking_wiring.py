# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-24 : réflexion de Qwen3.5 affichée à part, et jamais prise pour la réponse (NOxygen59, 12/12/2026)."""
import unittest
from pathlib import Path

VIEW = (Path(__file__).resolve().parents[1] / "App/Settings/AIModelViews.swift").read_text(encoding="utf-8")


class ChatThinkingWiring(unittest.TestCase):
    def test_block_shown_live_then_folded(self):
        self.assertIn("ChatThinking.split(m.text, thinkingStarted: streaming && thinkingOn)", VIEW)
        self.assertIn("ThinkingBlock(text: thinking, done: parts.thinkingDone)", VIEW)
        self.assertIn("let expanded = open ?? !done", VIEW)

    def test_answer_only_for_pages_keywords_and_actions(self):
        for fragment in ["listedPages(in: answerPart(messages[index].text)", "String(answerPart(terms).prefix(120))",
                         "copy(answerPart(m.text))", "saveToNotes(answerPart(m.text))", "speak(answerPart(m.text))",
                         "ShareSheetPresenter.present([answerPart(m.text)])", "answered = !answerPart(messages[index].text).isEmpty"]:
            self.assertIn(fragment, VIEW)

    def test_diagnostic_counts_reasoning(self):
        self.assertIn('counts.append(DiagnosticCount("reflexion", 1))', VIEW)


if __name__ == "__main__":
    unittest.main()

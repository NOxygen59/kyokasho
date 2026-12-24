# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-24 : réflexion de Qwen3.5 affichée à part, et jamais prise pour la réponse (NOxygen59, 12/12/2026)."""
import unittest
from pathlib import Path

VIEW = (Path(__file__).resolve().parents[1] / "App/Settings/AIModelViews.swift").read_text(encoding="utf-8")


class ChatThinkingWiring(unittest.TestCase):
    def test_block_shown_live_then_folded(self):
        self.assertIn("let parts = mine ? nil : ChatThinking.split(m.text)", VIEW)
        self.assertNotIn("thinkingStarted", VIEW)
        self.assertIn("ThinkingBlock(text: thinking, done: parts.thinkingDone)", VIEW)
        self.assertIn("let expanded = open ?? !done", VIEW)

    def test_answer_only_for_pages_keywords_and_actions(self):
        for fragment in ["listedPages(in: answerPart(messages[index].text)", "String(answerPart(terms).prefix(120))",
                         "copy(answerPart(m.text))", "saveToNotes(answerPart(m.text))", "speak(answerPart(m.text), index: index)",
                         "ShareSheetPresenter.present([answerPart(m.text)])", "answered = !answerPart(messages[index].text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty"]:
            self.assertIn(fragment, VIEW)

    def test_tags_written_around_model_output_only(self):
        self.assertIn("let thinks = thinkingOn\n        if thinks { messages[index].text += ChatThinking.start }", VIEW)
        self.assertIn("messages[index].text = ChatThinking.closed(messages[index].text)", VIEW)
        self.assertEqual(VIEW.count("for try await chunk in chat.stream(prompt"), 0)
        # L'historique d'un chat général passe par `GeneralChatPrompt.context`, qui ôte la réflexion (testé en Swift).
        self.assertIn("GeneralChatPrompt.context(earlier)", VIEW)
        self.assertIn("citedPages(in: answerPart(m.text), document: document)", VIEW)

    def test_user_questions_never_split(self):
        self.assertIn("previous.map { $0.role == .user ? $0.text : answerPart($0.text) }", VIEW)
        self.assertIn('"Assistant : ") + ($0.role == .user ? $0.text : answerPart($0.text))', VIEW)

    def test_app_notices_are_not_an_answer(self):
        self.assertIn("if !refused && !answered { messages[index].text = ChatThinking.prefixingAnswer(", VIEW)
        self.assertIn("return !answer.isEmpty && !answer.hasPrefix(ChatThinking.appMark)", VIEW)

    def test_empty_answer_exports_the_notice(self):
        self.assertIn("text: m.role == .user ? m.text : (answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.noAnswer : answer)", VIEW)

    def test_imported_models_never_folded(self):
        self.assertIn("thinkingOn = ModelSpec.isQwen35Family(spec.id) && !LocalModels.isLocal(spec.id) && loaded.thinking", VIEW)

    def test_search_terms_drop_app_mark(self):
        self.assertIn("terms += chunk.replacingOccurrences(of: ChatThinking.appMark, with: \"\")", VIEW)

    def test_mark_only_from_the_app(self):
        self.assertIn("chunk.replacingOccurrences(of: ChatThinking.appMark, with: \"\")", VIEW)

    def test_diagnostic_counts_reasoning(self):
        self.assertIn('counts.append(DiagnosticCount("reflexion", 1))', VIEW)


if __name__ == "__main__":
    unittest.main()

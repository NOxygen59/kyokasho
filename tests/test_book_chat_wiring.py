# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-CHAT-LIVRE-001 : câblage du chat du livre (le comportement est éprouvé en Swift : BookChatPagesTests,
BookChatPromptTests, ChatExportTests)."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEW = (ROOT / "App/Settings/AIModelViews.swift").read_text(encoding="utf-8")
KNOWLEDGE = (ROOT / "App/Library/DocumentKnowledge.swift").read_text(encoding="utf-8")


class BookChatWiringTests(unittest.TestCase):
    def send(self):
        return re.search(r"private func send\(\) \{.*?\n    \}\n", VIEW, re.S).group(0)

    def test_pages_come_from_the_range_parser(self):
        self.assertIn("BookChatPages.pages(in: question, pageCount: document.pageCount, label: document.pageLabel)", KNOWLEDGE)
        self.assertNotIn("NSRegularExpression", KNOWLEDGE)
        self.assertIn("requestedPages.count > BookChatPages.maxPages", self.send())

    def test_thread_is_always_kept_in_a_conversation(self):
        send = self.send()
        self.assertIn("let followUp = !previous.isEmpty", send)
        self.assertNotIn("isFollowUp", VIEW)
        # Les pages de la réponse précédente servent quand la question n'en trouve pas de nettes.
        self.assertIn("citedLinks(earlier, document: document).pages.prefix(BookChatPages.maxPages)", send)
        self.assertLess(send.index("citedLinks(earlier"), send.index("Recette 1.5.6 (5.3)"))

    def test_french_translation_and_lexicon_reach_the_model(self):
        send = self.send()
        self.assertIn('DocumentAITextStore.read(documentId: document.id, reader: "fr", page: $0.page)', send)
        self.assertIn("BookChatPrompt.source(label:", send)
        self.assertIn("BookChatPrompt.glossaryTerms(in: sources, question: prompt, glossary: DomainLexicon.shared.glossary", send)

    def test_conversation_export(self):
        self.assertIn("Button { exportConversation() }", VIEW)
        export = re.search(r"private func exportConversation\(\) \{.*?\n    \}\n", VIEW, re.S).group(0)
        self.assertIn("FileManager.default.temporaryDirectory", export)
        self.assertIn("ShareSheetPresenter.present([url])", export)

    def test_diagnostic_journeys(self):
        send = self.send()
        self.assertIn('DiagnosticJourney(.chat, "chat_livre"', send)
        self.assertIn('journey.succeed("chat_reponse"', send)
        self.assertIn('journey.cancel("chat_reponse")', send)
        self.assertIn('journey.fail("chat_reponse", error)', send)
        export = re.search(r"private func exportConversation\(\) \{.*?\n    \}\n", VIEW, re.S).group(0)
        self.assertIn('journey.fail("chat_export_ecriture", error)', export)


if __name__ == "__main__":
    unittest.main()

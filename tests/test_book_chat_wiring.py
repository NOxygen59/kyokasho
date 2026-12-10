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
        self.assertIn("BookChatPages.request(in: question, pageCount: document.pageCount, label: document.pageLabel)", KNOWLEDGE)
        self.assertNotIn("NSRegularExpression", KNOWLEDGE)
        send = self.send()
        self.assertIn("let request = DocumentKnowledge.pageRequest(prompt, document: document)", send)
        self.assertIn("if request.truncated && !refused {", send)
        self.assertIn("request.missing", send)
        # Revue Codex B1 : une question qui nomme des pages ne tombe jamais dans la recherche libre.
        self.assertIn("if request.explicit {", KNOWLEDGE)
        self.assertIn("!request.explicit && (passages.first?.score ?? 0) < 2", send)

    def test_thread_is_always_kept_in_a_conversation(self):
        send = self.send()
        self.assertIn("BookChatPrompt.context(sources: sources, title: document.title, dialogue: dialogue)", send)
        self.assertIn("chat.stream(prompt, context: context)", send)
        self.assertNotIn("isFollowUp", VIEW)
        # Les pages de la réponse précédente servent quand la question n'en trouve pas de nettes.
        self.assertIn("citedLinks(earlier, document: document).pages.prefix(BookChatPages.maxPages)", send)
        self.assertLess(send.index("citedLinks(earlier"), send.index("Recette 1.5.6 (5.3)"))

    def test_french_translation_and_lexicon_reach_the_model(self):
        send = self.send()
        self.assertIn('DocumentAITextStore.readTranslation(documentId: document.id, language: "fr", page: $0.page)', send)
        self.assertIn("BookChatPrompt.source(label:", send)
        self.assertIn("BookChatPrompt.glossaryTerms(in: sources, question: prompt, glossary: DomainLexicon.shared.glossary", send)

    def test_conversation_export(self):
        self.assertIn("Button { exportConversation() }", VIEW)
        export = re.search(r"private func exportConversation\(\) \{.*?\n    \}\n", VIEW, re.S).group(0)
        self.assertIn("FileManager.default.temporaryDirectory", export)
        self.assertIn('"ChatExport-\\(UUID().uuidString)"', export)
        self.assertIn("onReleased: {", export)
        self.assertNotIn("asyncAfter", export)

    def test_diagnostic_journeys(self):
        send = self.send()
        self.assertIn('DiagnosticJourney(.chat, "chat_livre"', send)
        self.assertIn('journey.succeed("chat_reponse"', send)
        self.assertIn('journey.cancel("chat_reponse")', send)
        self.assertIn('journey.fail("chat_reponse", error)', send)
        export = re.search(r"private func exportConversation\(\) \{.*?\n    \}\n", VIEW, re.S).group(0)
        self.assertIn('journey.fail("chat_export_ecriture", error)', export)
        # Revue Codex B6 : succès seulement dans le rappel de présentation de UIKit.
        self.assertIn('onPresented: {\n            journey.succeed("chat_export"', export)
        self.assertIn('journey.refuse("chat_export_sans_fenetre")', export)
        self.assertIn("objc_setAssociatedObject(controller, &lifetimeKey, lifetime", VIEW)
        self.assertIn('if journey.fail("chat_export_presentation", cause: .inconnue) {', export)
        self.assertIn("if error == Self.exportFailed { error = nil }", export)

    def test_stop_never_reports_success(self):
        send = self.send()
        # Revue Codex B4/B5 : contrôle d'annulation avant toute issue, refus et réponse vide distingués du succès.
        tail = send[send.index("try Task.checkCancellation()\n                lastDuration"):]
        self.assertIn("try Task.checkCancellation()\n                lastDuration", send)
        # Revue Codex B5 (passage 2) : réponse jugée avant les avis de l'app ; ✓ seulement en cas de succès.
        self.assertLess(send.index("answered = refused ||"), send.index("if !notices.isEmpty"))
        self.assertLess(tail.index('journey.succeed("chat_reponse"'), tail.index("✓ réponse"))
        self.assertLess(tail.index('journey.refuse("chat_sans_lecture"'), tail.index('journey.succeed("chat_reponse"'))
        self.assertIn('journey.fail("chat_reponse_vide", cause: .inconnue', tail)
        self.assertIn("settings.instructions = BookChatPrompt.instructions", VIEW)
        self.assertIn("chat.stream(lookup, context: thread)", send)
        self.assertGreaterEqual(send.count("try Task.checkCancellation()"), 5)
        self.assertIn("await old?.value\n                            messages = []", VIEW)


if __name__ == "__main__":
    unittest.main()

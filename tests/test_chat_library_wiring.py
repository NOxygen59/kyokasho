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
        self.assertIn("library.setMessages(messages, replacing: synced, of: selectedConversation, in: key)", function("save"))

    def test_idle_screen_writes_nothing_and_follows_the_shared_copy(self):
        self.assertIn("guard messages != synced, let selectedConversation else { library.retry(key); return }", function("save"))
        self.assertIn("guard answering == nil, selectedConversation != nil, messages == synced else { return }", function("adopt"))
        self.assertIn(".onChange(of: stored) { _ in adopt() }", VIEW)

    def test_one_answer_at_a_time_and_always_released(self):
        send = function("send")
        moved = "guard stored == synced else { adopt(); return }"
        self.assertLess(send.index(moved), send.index("guard library.beginAnswer(conversation, in: key) else { return }"))
        self.assertLess(send.index("library.beginAnswer("), send.index('draft = ""'))
        self.assertLess(function("regenerate").index(moved), function("regenerate").index("messages.removeLast(2)"))
        self.assertIn(".onChange(of: answering == nil) { if $0 { adopt() } }", VIEW)
        self.assertTrue(re.search(r"answering = nil\n +save\(\)\n +library\.endAnswer\(conversation\)\n        \}\n    \}\n$", send))
        self.assertIn("if answering == nil { messages = synced }", function("regenerate"))

    def test_failures_are_reported(self):
        shared = (APP / "Settings/ChatLibraryShared.swift").read_text(encoding="utf-8")
        for step in ("chat_conversations_lecture", "chat_conversations_ecriture"):
            self.assertIn(f'Diagnostics.failure("{step}", zone: .chat, error: error, documentId: key.documentId)', shared)
        delete = shared[shared.index("func erase("):]
        self.assertEqual(delete.count("journey.succeed("), 1)
        self.assertEqual(delete.count('journey.fail("chat_suppression_ecriture", error)'), 1)
        self.assertIn("if library.unsaved.contains(key) {", VIEW)
        # Échec : la sélection reste pour réessayer.
        self.assertIn("{ failure = reason } else { picked.subtract(items) }", (APP / "Library/ConversationList.swift").read_text(encoding="utf-8"))

    def test_refused_save_never_shortens_messages_during_an_answer(self):
        self.assertIn("else if answering == nil { messages = stored ?? messages; synced = messages }", function("save"))
        self.assertLess(function("send").rindex("answering = nil"), function("send").rindex("save()"))

    def test_general_chat_starts_again_from_the_shown_messages(self):
        # v140 : la mémoire gardée par la session (autre conversation, réponse relancée ou arrêtée) ne sert jamais.
        self.assertIn("selectedChat.start(history: [],", VIEW)
        general = function("send")
        general = general[general.index("// L'IA repart des messages affichés"):]
        steps = ["await chat.reset()", "messages.dropLast(2)", "ChatCards.context(for: prompt, dictionary)",
                 "let context = [cards, GeneralChatPrompt.context(earlier)]", "chat.stream(prompt, context: context.isEmpty ? nil : context)"]
        self.assertEqual(sorted(steps, key=general.index), steps)
        self.assertIn("selectedChat.glossary = general ? [] : DomainLexicon.shared.glossary", VIEW)

    def test_general_chat_has_its_own_settings(self):
        self.assertNotRegex(VIEW, r"AIChatSettingsStore\.(load|save)\((?![^\n]*general: general\))")
        self.assertIn("fixedModel: true, general: general)", VIEW)

    def test_delete_and_rename_keep_the_conversation_asked_for(self):
        self.assertIn("deleteTarget = selectedConversation", VIEW)
        self.assertIn("guard let target, target == selectedConversation, answering == nil else { return }", function("delete"))
        self.assertIn("{ [deleteTarget] in delete(deleteTarget) }", VIEW)
        names = (APP / "Library/ConversationList.swift").read_text(encoding="utf-8")
        self.assertIn("{ [renameTarget] in rename(renameTarget) }", names)
        self.assertIn("library.rename(target.id, in: target.key", names)
        self.assertIn(".onChange(of: selectedConversation) { if $0 != deleteTarget { deleteTarget = nil } }", VIEW)

    def test_opening_a_chat_writes_nothing(self):
        for name in ("loadConversations", "startSelectedModel"):
            self.assertNotRegex(function(name), r"library\.(set|add|rename|delete|retry)")

    def test_new_chat_stays_in_the_folder_of_the_open_one(self):
        body = function("newConversation")
        self.assertIn("first { $0.id == selectedConversation }?.folderId", body)
        self.assertIn("in: key, folder: folder)", body)


if __name__ == "__main__":
    unittest.main()

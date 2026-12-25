# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Relecture de la vague 139 par Codex : câblages que les tests Swift ne voient pas."""
import pathlib
import unittest

APP = pathlib.Path(__file__).resolve().parents[1] / "App"


def text(path):
    return (APP / path).read_text(encoding="utf-8")


class RetoursCodexV139Tests(unittest.TestCase):
    def test_late_translation_never_replaces_a_correction(self):
        body = text("Dictionary/DefinitionTranslation.swift")
        body = body[body.index("func translate(_ term"):body.index("func set(_ key")]
        guard = "guard entry(for: term)?.status != .edited else { return }"
        self.assertLess(body.index("try await DeepLService"), body.index(guard))
        self.assertLess(body.index(guard), body.index("set(key"))

    def test_card_ignores_a_touch_while_loading_and_keeps_long_words(self):
        popup = text("Dictionary/LookupPopup.swift")
        handle = popup[popup.index("private func handle(_ message"):]
        self.assertLess(handle.index("if case .loading? = session.current { return }"), handle.index("session.push(text)"))
        self.assertNotIn("prefix(80)", popup)
        self.assertIn("!EnglishSenses.isFrench(title:", popup)
        self.assertIn("if !dictionaryModel.hasLookupDictionaries, !isKanji {", popup)

    def test_page_tells_which_sections_are_open(self):
        web = text("Dictionary/LookupWebView.swift")
        self.assertIn("WKUserScript(source: PageScroll.script", web)
        self.assertIn('case "opened": scroll.note(opened:', web)

    def test_regenerating_keeps_the_previous_answer_until_a_new_one(self):
        chat = text("Settings/AIModelViews.swift")
        self.assertIn("send(replacing: previous)", chat)
        self.assertIn("if previous.isEmpty { save() }", chat)
        restore = chat.index("messages.replaceSubrange((index - 1)...index, with: previous)")
        self.assertLess(restore, chat.index("answering = nil\n            save()"))

    def test_unreadable_cards_leave_no_old_copy_to_save(self):
        reload = text("Review/DocumentCardsView.swift").split("private func reload()")[1]
        self.assertIn("cards = []", reload[reload.index("catch"):])

    def test_serial_corrections_never_write_over_a_newer_page(self):
        body = text("Library/DocumentAnalysisService.swift")
        body = body[body.index("OCRReferenceDiff.suggestions(snapshot"):]
        self.assertLess(body.index("guard !Task.isCancelled else { return }"), body.index("== snapshot else { continue }"))
        self.assertLess(body.index("== snapshot else { continue }"), body.index("ocr.store(page"))

    def test_clearing_the_cache_keeps_the_update_ready_to_share(self):
        self.assertIn("item.lastPathComponent != update, !CacheCleanup.manualKeeps(", text("Settings/StorageUsage.swift"))

    def test_two_copies_of_a_chat_are_two_rows(self):
        source = text("Library/ConversationList.swift")
        self.assertIn("private struct Row: Hashable { let key: ChatLibrary.Key; let conversation: UUID }", source)
        self.assertEqual(source.count(".tag(item.row)"), 2)
        self.assertNotIn("pending = [item.id]", source)

    def test_refused_or_interrupted_retry_keeps_the_answer(self):
        chat = text("Settings/AIModelViews.swift")
        self.assertIn("if !previous.isEmpty, refused || !hasAnswer(messages[index].text) {", chat)
        save = chat.split("    private func save() {", 1)[1]
        self.assertLess(save.index('if relaunching, !hasAnswer(messages.last?.text ?? "") { return }'), save.index("library.setMessages("))
        end = chat[chat.index("            relaunching = false\n"):]
        self.assertLess(end.index("answering = nil"), end.index("save()"))

    def test_deleting_only_touches_the_rows_on_screen(self):
        chats = text("Library/ConversationList.swift")
        delete = chats[chats.index("private func delete()"):]
        self.assertIn("books.filter { !isCollapsed($0.id) }", delete)
        self.assertIn("generalItems.filter(isVisible)", delete)
        self.assertIn("Dictionary(grouping: pending, by: \\.key)", delete)


if __name__ == "__main__":
    unittest.main()

# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Idées acceptées le 25/12/2026 : branchements que les tests Swift ne voient pas."""
import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


def read(name):
    return (APP / name).read_text(encoding="utf-8")


class IdeasTests(unittest.TestCase):
    def test_search_never_hides_a_match_nor_keeps_a_hidden_selection(self):
        view = read("Library/ConversationList.swift")
        self.assertIn("!searching && collapsed.contains(id)", view)
        self.assertEqual(view.count("collapsed.contains("), 1, "tout passe par isCollapsed")
        self.assertIn(".onChange(of: query) { _ in picked = [] }", view)
        self.assertIn("if !Task.isCancelled { query = typed }", view)
        self.assertIn("bar(empty: books.isEmpty && chats.isEmpty && !searching)", view)

    def test_every_home_says_how_long_was_read_today(self):
        self.assertIn("caption: content.readToday", read("Library/HomeControls.swift"))
        library = read("Library/LibraryView.swift")
        self.assertEqual(library.count("ReadingStats.time("), 1, "un seul calcul pour la carte et la barre")

    def test_both_texts_without_furigana_can_be_pinched(self):
        pinch = read("Study/TextPinch.swift")
        self.assertIn("gesture !== pinch || bounds.contains(", pinch, "le défilement du panneau n'est pas filtré")
        self.assertIn("if again { self.keep(outer, again: false) }", pinch)
        panel = read("Study/StudyPanel.swift")
        self.assertEqual(panel.count(".background(TextPinch(scale: $textScale))"), 2)
        self.assertEqual(panel.count(".background(TextPinch.Block())"), 2)
        formatted = re.search(r"struct FormattedOCRText: View \{.*?\n\}\n", panel, re.S).group(0)
        self.assertNotIn("Atelier.jp)", formatted)

    def test_long_press_on_back_lists_open_words(self):
        popup = read("Dictionary/LookupPopup.swift")
        self.assertIn("} primaryAction: { session.back() }", popup)
        self.assertIn("session.back(to: index)", popup)
        self.assertIn("!bubble.session.held, !bubble.session.canGoBack { closeBubble() }", read("Study/StudyPanel.swift"),
                      "aller vers la liste ne ferme pas la bulle")
        self.assertIn("guard depth > 0, depth < stack.count else { return }", popup)


if __name__ == "__main__":
    unittest.main()

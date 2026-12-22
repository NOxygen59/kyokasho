# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Survol avec Maj (AV-UX-C-18), dans le code de l'app que `swift test` ne compile pas."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class HoverShiftTests(unittest.TestCase):
    def test_same_word_does_not_reopen_and_cancels_the_pending_close(self):
        script = read("App/Study/FuriganaText.swift")
        self.assertIn("var same=sameWord(hovered,s); hovered=s; if(!same){open(s,true)}", script)
        self.assertIn('data-s=\\"\\(from)\\"', script)
        panel = read("App/Study/StudyPanel.swift")
        self.assertLess(panel.index("hoverGate.opened()"), panel.index("bubble.wordRect == wordRect { return }"))
        self.assertEqual(panel.count("hoverGate.opened()"), 1)

    def test_shift_released_early_cancels_the_search(self):
        screen = read("App/Reader/ReaderScreen.swift")
        self.assertIn("if !pressed, !reader.hoverLookup { reader.hoverTask?.cancel() }", screen)
        self.assertIn(".onChange(of: lookup.match)", screen)
        hover = read("App/Reader/ReaderController+Navigation.swift").split("@objc func handleHover", 1)[1].split("@objc func", 1)[0]
        self.assertLess(hover.index("await self.lookup(at: point, fromHover: true)"), hover.index("self.lookupOpenedByShiftOnly ="))

    def test_swept_words_are_not_consultations(self):
        push = read("App/Dictionary/LookupPopup.swift").split("func push(", 1)[1].split("func pushKanji", 1)[0]
        self.assertLess(push.index("guard await dwelled()"), push.index("dictionary.remember("))
        self.assertIn("guard await session.dwelled() else { return }", read("App/Dictionary/LookupPopup.swift"), "DeepL aussi")

    def test_presence_on_the_word_is_computed_not_remembered(self):
        source = read("App/Reader/ReaderController.swift")
        self.assertIn("case .page(let point): return isOnLookupWord(point)", source)
        self.assertIn("case .away: return false", source)
        self.assertIn(".onHover { reader.hoverPlace = $0 ? .card : .away }", read("App/Reader/ReaderScreen.swift"))
        present = source.split("func present(text:", 1)[1]
        self.assertLess(present.index("if hover { hoverPlace = .found }"), present.index("lookupCharacterRects.first == rects.first { return }"))

    def test_the_panel_closing_delay_is_not_time_on_the_word(self):
        panel = read("App/Study/StudyPanel.swift")
        end = panel.split("case .hoverEnd:", 1)[1].split("case .tapOutside:", 1)[0]
        self.assertLess(end.index("lookup?.isPointerOnWord = { false }"), end.index("asyncAfter"))
        opened = panel.split("hoverGate.opened()", 1)[1]
        self.assertLess(opened.index("session.isPointerOnWord = { true }"), opened.index("bubble.wordRect == wordRect { return }"))
        self.assertIn("bubble.session.isPointerOnWord = { inside }", panel)

    def test_highlight_follows_nested_scroll_views(self):
        self.assertIn("[$0 as? UIScrollView].compactMap { $0 } + scrolls(in: $0)", read("App/Reader/ReaderController.swift"),
                      "sans `??` : l'addition passe avant lui et la page intérieure n'était pas suivie")

    def test_replaced_document_forgets_the_old_place(self):
        source = read("App/Reader/ReaderController.swift")
        self.assertEqual(source.count("pdfView.document = "), source.count("        forgetLookupPlace()\n"))

    def test_a_closed_card_stops_waiting(self):
        close = read("App/Study/StudyPanel.swift").split("private func closeBubble(", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(close.index("open.session.settle()"), close.index("asyncAfter"))
        leaving = read("App/Reader/ReaderScreen.swift").split("reader.close()", 1)[1][:80]
        self.assertIn("lookup.clear()", leaving)

    def test_dead_web_pages_are_reloaded_twice_at_most(self):
        for path in ("App/Dictionary/LookupWebView.swift", "App/Study/FuriganaText.swift", "App/Review/CardWebView.swift"):
            body = read(path).split("webViewWebContentProcessDidTerminate", 1)[1].split("\n        }\n", 1)[0]
            self.assertIn("reloads < 2", body, path)
            self.assertNotIn("play(", body, path)


if __name__ == "__main__":
    unittest.main()

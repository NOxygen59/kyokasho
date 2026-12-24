# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Fiche du dictionnaire (vague 139), dans le code de l'app que `swift test` ne compile pas."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class DictionaryCardTests(unittest.TestCase):
    def test_back_returns_to_the_place_left(self):
        web = read("App/Dictionary/LookupWebView.swift")
        update = web.split("func updateUIView(", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(update.index("scroll.show(page, leavingAt: view.scrollView.contentOffset.y"), update.index("load(in: view"))
        # Même mot ouvert depuis lui-même : le HTML ne change pas, la page est quand même rechargée.
        self.assertIn("if returning || coordinator.lastHTML != html", update)
        finish = web.split("didFinish navigation", 1)[1].split("\n        }\n", 1)[0]
        # Les lignes « FR » changent la hauteur : la position vient après elles.
        self.assertLess(finish.index("showRows(in: webView)"), finish.index("scroll.loaded()"))
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn("trail.follow(depth: stack.count)", popup.split("var stack: [Page]", 1)[1].split("\n    }\n", 1)[0])
        self.assertIn("page: session.pageID", popup)

    def test_examples_get_readings(self):
        self.assertIn("renderer.rubies = { Furigana.rubies(for: $0)", read("App/Dictionary/LookupPopup.swift"))

    def test_deepl_state_belongs_to_a_word(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn("busy: translating.contains(key), error: translateErrors[key]", popup)
        translate = popup.split("func translateFrench(", 1)[1]
        self.assertLess(translate.index("guard !Task.isCancelled"), translate.index("translateErrors[key] = error"))

    def test_missing_audio_is_said(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        # Les deux boutons Écouter passent par `handle`, qui répond et ne retient pas la fiche.
        self.assertIn("handle(.audio(term: term.expression, reading: term.reading))", popup)
        audio = popup.split("case .audio(let term, let reading):", 1)[1].split("case .french", 1)[0]
        self.assertIn("Task { [dictionaryModel, toast = $toast] in", audio)
        self.assertIn("== .notFound", audio)

    def test_panel_sees_the_card_being_created(self):
        panel = read("App/Study/StudyPanel.swift").split("struct StudyTextTab", 1)[1]
        self.assertIn("@EnvironmentObject private var review: ReviewModel", panel)
        self.assertEqual(panel.count("added: review.keys"), 2)


if __name__ == "__main__":
    unittest.main()

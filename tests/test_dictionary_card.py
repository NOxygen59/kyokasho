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

    def test_opening_the_menu_starts_nothing(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        opened = popup.split("@Published var menuOpen = false {", 1)[1].split("\n    }\n", 1)[0]
        row = popup.split("private var translateRow", 1)[1].split("\n    }\n", 1)[0]
        for part in (opened, row):
            self.assertNotRegex(part, r"\bask\(|\bact\(|translateFrench\(")
        # Un autre mot le referme ; replié, il ne retient ni le survol ni Maj.
        stack = popup.split("var stack: [Page]", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("if pageID != page { menuOpen = false }", stack)
        self.assertIn("return menuOpen && (", popup.split("var held: Bool", 1)[1].split("\n    }\n", 1)[0])

    def test_deepl_waits_for_the_network_and_its_setting(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn("guard showsDeepL, let term", popup.split("var deepLTerm: TermResult?", 1)[1].split("\n    }\n", 1)[0])
        self.assertIn("guard autoTranslate, deepl.hasKey, deepl.online, let term = deepLTerm", popup)
        line = read("App/Dictionary/DefinitionTranslation.swift").split("struct DefinitionTranslationLine", 1)[1]
        # Hors ligne, seule la demande est grisée : une traduction gardée se lit avant ce test.
        self.assertLess(line.index("if let entry {"), line.index(".disabled(!deepl.online)"))
        self.assertIn("@AppStorage(DefinitionTranslations.shownKey)", read("App/Dictionary/DictionaryViews.swift"))

    def test_deepl_starts_again_when_the_network_returns(self):
        self.assertIn('.task(id: deepLTerm.map { "\\(DefinitionTranslations.key($0))|\\(deepl.online)" })', read("App/Dictionary/LookupPopup.swift"))

    def test_emptied_field_removes_the_kept_word(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn('"write" where text.isEmpty: keep(nil,', popup)
        self.assertLess(popup.index('case "write" where text.isEmpty && kept == nil: break'), popup.index('"write" where text.isEmpty: keep(nil,'))
        self.assertIn('act("write", text)', read("App/Dictionary/FrenchWords.swift"))
        # Les propositions affichées sont relues avant le geste : retirer le mot ne les efface pas.
        self.assertLess(popup.index("if case .choices(let shown, _)? = french[sense] { choices = shown }"), popup.index('case "go": ask(sense)'))
        self.assertIn('keep(nil, for: sense, choices: choices)', popup)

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

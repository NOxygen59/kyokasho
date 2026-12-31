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
        self.assertLess(update.index("scroll.show(page, leavingAt: offset)"), update.index("load(in: view"))
        # Même mot ouvert depuis lui-même : le HTML ne change pas, la page est quand même rechargée.
        self.assertIn("if returning || coordinator.lastHTML != html", update)
        # Phrases du livre arrivées avant la fin du premier chargement : la position de l'onglet quitté n'est pas reprise.
        self.assertIn("if keepsPlace, !coordinator.isLoading, coordinator.lastHTML != html {", update)
        finish = web.split("didFinish navigation", 1)[1].split("\n        }\n", 1)[0]
        # Les lignes « FR » changent la hauteur : la position vient après elles.
        self.assertLess(finish.index("showRows(in: webView)"), finish.index("scroll.loaded()"))
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn("trail.follow(depth: stack.count)", popup.split("var stack: [Page]", 1)[1].split("\n    }\n", 1)[0])
        self.assertIn("page: session.pageID", popup)

    def test_the_word_stays_when_the_tab_changes(self):
        """Fenêtre à onglets (25/12/2026) : carte, son et niveau suivent le mot, pas le kanji affiché ; une page par onglet."""
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn("= stack.last", popup.split("var currentTerms: [TermResult] {", 1)[1].split("\n    }\n", 1)[0])
        self.assertIn("trail.current * 100", popup.split("var pageID: Int {", 1)[1].split("\n", 1)[0])
        # Relecture du 25/12/2026 : Retour sur l'onglet d'un kanji dont la page a été vidée le recharge.
        self.assertIn("loadKanji(character)", popup.split("func back(to index", 1)[1].split("\n    }\n", 1)[0])
        # Changer d'onglet ou de dictionnaire ne lance rien à l'IA.
        self.assertNotRegex(popup.split("func select(_ tab: Tab)", 1)[1].split("\n    }\n", 1)[0], r"\btranslate\(|\bask\(")

    def test_book_examples_are_read_off_the_main_thread_and_only_in_their_tab(self):
        load = read("App/Dictionary/LookupPopup.swift").split("private func loadBookExamples()", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("guard session.tab == .examples", load)
        self.assertLess(load.index("Task.detached"), load.index("DocumentAITextStore.read("))
        self.assertIn("work.cancel()", load)

    def test_examples_get_readings(self):
        self.assertIn("renderer.rubies = { Furigana.rubies(for: $0)", read("App/Dictionary/LookupPopup.swift"))

    def test_deepl_state_belongs_to_a_word(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        self.assertIn("busy: translating.contains(key), error: translateErrors[key]", popup)
        translate = popup.split("func translateFrench(", 1)[1]
        self.assertLess(translate.index("guard !Task.isCancelled"), translate.index("translateErrors[key] = error"))

    def test_opening_the_menu_starts_nothing(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        opened = popup.split("@Published var menuOpen = false {", 1)[1].split("\n", 1)[0]
        row = popup.split("private var translateRow", 1)[1].split("private var translateMenu", 1)[0]
        writing = popup.split("private func stopWriting()", 1)[1].split("\n    }\n", 1)[0]
        for part in (opened, row, writing):
            self.assertNotRegex(part, r"\bask\(|\bact\(|translateFrench\(|session\.translate\(")
        # Un autre mot ferme ses saisies ; replié, il ne retient ni le survol ni Maj.
        stack = popup.split("var stack: [Page]", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("if trail.current != page { stopWriting() }", stack)
        self.assertIn("|| menuOpen && (", popup.split("var held: Bool", 1)[1].split("\n    }\n", 1)[0])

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
        self.assertLess(popup.index('case "write" where text == kept?.text ?? "": break'), popup.index('"write" where text.isEmpty: keep(nil,'))
        self.assertIn('act("write", text)', read("App/Dictionary/FrenchWords.swift"))
        # Les propositions affichées sont relues avant le geste : retirer le mot ne les efface pas.
        self.assertLess(popup.index("if case .choices(let shown, _)? = french[sense] { choices = shown }"), popup.index('case "go": ask(sense)'))
        self.assertIn('keep(nil, for: sense, choices: choices)', popup)
        self.assertIn('action == "write" ? KeptWord.written(text, for: sense, choices: choices)', popup)
        # « Déjà choisi » : il garde son origine, sinon un mot de l'IA passait dans « Ta traduction ».
        self.assertIn("return .ask(old: old(for: sense).map(\\.text))", popup)
        # Le menu et la fiche disent la même origine, même après « Refaire » (relecture Codex du 31/12/2026).
        self.assertIn('case "pick" where text == kept?.text && kept?.isFromAI == true', popup)
        menu = (ROOT / "App/Dictionary/FrenchWords.swift").read_text(encoding="utf-8")
        self.assertIn("let selected = text == kept?.text && kept?.isFromAI == true", menu)
        self.assertIn("if let kept, !kept.isFromAI || !choices.contains(where: { $0.text == kept.text })", menu)
        self.assertIn("choices += old(for: sense).first { $0.text == text }?.choices.filter { $0.text == text } ?? []", popup)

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

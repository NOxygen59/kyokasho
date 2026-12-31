# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Retours de la recette 1.8.6 (141), 26/12/2026."""
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


def text(path):
    return (APP / path).read_text(encoding="utf-8")


class Recette141Tests(unittest.TestCase):
    def test_local_translations_have_their_own_box_after_the_dictionary(self):
        rows = text("Dictionary/LookupPopup.swift").split("private var rows: [String: String]", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("FrenchRow.box(mine: shown(byAI: false), words: shown(byAI: true), texts: texts)", rows)
        self.assertIn('session.rowID("fr-0-0")', rows)
        renderer = (APP.parent / "Packages/KyokashoKit/Sources/DictionaryKit/GlossaryRenderer.swift").read_text(encoding="utf-8")
        self.assertIn("definitions(first, index: 0, source: source) + Self.frenchPlace", renderer)
        # Dans le menu, le texte n'était pas touchable mot par mot : il n'y est plus répété.
        line = text("Dictionary/FrenchWords.swift").split("struct FrenchTextLine", 1)[1]
        self.assertNotIn("Text(verbatim: french)", line)

    def test_zooming_out_follows_the_fingers(self):
        coordinator = text("Study/FuriganaText.swift")
        changed = coordinator.split("func pinchChanged", 1)[1].split("case .ended", 1)[0]
        self.assertIn("followZoomOut(web, outer)", changed)
        follow = coordinator.split("private func followZoomOut", 1)[1].split("\n        }\n", 1)[0]
        self.assertIn("scroll.contentSize.height <= scroll.bounds.height + 1", follow)

    def test_a_previous_pinch_never_uses_the_next_anchor(self):
        """Relecture Codex du 26/12/2026 : deux pincements en moins de 0,35 s."""
        self.assertEqual(text("Study/FuriganaText.swift").count("self.pinch == pinch"), 2)

    def test_forms_tab_only_when_the_word_conjugates(self):
        popup = text("Dictionary/LookupPopup.swift")
        self.assertIn("(conjugation == nil ? [] : [.forms])", popup)
        changed = popup.split("private func changed()", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("conjugationCache = nil", changed)

    def test_the_dictionary_is_a_notebook_until_something_is_typed(self):
        lexicon = text("Dictionary/LexiconView.swift")
        self.assertIn(".opacity(isSearching ? 0 : 1).allowsHitTesting(!isSearching)", lexicon)
        self.assertIn("if isSearching || !dictionaryModel.hasTermDictionaries { list }", lexicon)
        self.assertIn("notebook.show(expression: word.expression, reading: word.sortReading)", lexicon)
        # Vus à l'iPad simulé : le clavier redécoupait les pages, et les pages effaçaient la barre de navigation (bouton OK).
        self.assertLess(lexicon.index(".background { GridBackground() }"), lexicon.index(".ignoresSafeArea(.keyboard)"))
        self.assertIn('label: String(localized: "Bibliothèque")) { dismiss() }', lexicon)
        view = text("Dictionary/NotebookView.swift")
        self.assertIn(".id(layout)\n", view)
        # Demande du 26/12/2026 : le numéro de page se tape dans la barre, comme dans le lecteur, pas dans une fenêtre d'iOS.
        self.assertNotIn(".appAlert(", view)
        self.assertIn(".offset(y: typingPage ? lift : 0)", view)
        self.assertIn("if #available(iOS 16.4, *) { safeAreaRegions = [] }", view)
        # Recette du 26/12/2026 : au clavier, ← → allaient dans la recherche au lieu de tourner les pages.
        self.assertIn("if !isSearching, !showEntry {\n                ReaderArrowKeysHost(owner: notebook)", lexicon)
        self.assertEqual(view.count("size: 56, reach: 16) { model.turn(forward: "), 2)
        # Un toucher ouvre le mot au lieu de tourner la page ; une feuille tenue par un doigt n'est jamais remplacée.
        self.assertIn("where recognizer is UITapGestureRecognizer { recognizer.isEnabled = false }", view)
        self.assertIn("guard !isTurning(controller) else {", view)
        self.assertIn("if shown?.epoch != parent.model.epoch {", view)
        self.assertIn("guard scope == .mine, !Task.isCancelled else { return }", text("Dictionary/NotebookModel.swift"))
        # Aux couleurs du thème : aucune couleur écrite dans la vue.
        self.assertNotRegex(view, r"\bColor\(|\.(red|orange|yellow|green|blue|purple|pink)\b")

    def test_notebook_failures_are_logged_without_content(self):
        model = text("Dictionary/NotebookModel.swift")
        journal = (APP.parent / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticExportJournal.swift").read_text(encoding="utf-8")
        for step in ("cahier_ouverture", "cahier_livre_lecture", "cahier_page_lecture"):
            self.assertIn(f'"{step}"', model)
            self.assertIn(f'"{step}"', journal)

    def test_scan_cleaning_is_last_in_ai_settings(self):
        settings = text("Settings/SettingsNavigation.swift")
        self.assertGreater(settings.index("Améliorer un scan · ancien"), settings.index('tr("Options avancées"'))


if __name__ == "__main__":
    unittest.main()

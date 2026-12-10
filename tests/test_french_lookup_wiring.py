# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DICO-FR-001 (validé par NOxygen59 le 10/12/2026) : câblage des mots français touchables.

La recherche elle-même est éprouvée par `DictionaryKitTests/FrenchLookupTests` ; ce test garde les branchements de l'app,
que `swift test` ne voit pas : traduction DeepL et traduction IA touchables, routage du mot français vers le dictionnaire
français → français, et ce dictionnaire tenu à l'écart des recherches japonaises."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class FrenchLookupWiringTests(unittest.TestCase):
    def test_deepl_translation_words_open_the_lookup_bubble(self):
        panel = read("App/Study/StudyPanel.swift")
        self.assertIn("TranslationWordsView(text: shown, hoverReset: hoverReset) { handleLookup($0) }", panel)
        self.assertIn("FuriganaTextView.frenchMarkup(text)", panel)
        self.assertNotIn("Text(shown)", panel, "la traduction n'est plus un texte inerte")

    def test_ai_translation_words_are_touchable_only_in_french(self):
        layout = read("App/Study/AILayoutView.swift")
        self.assertIn('language == "fr" ? FuriganaTextView.frenchMarkup(s) : FuriganaTextView.escape(s)', layout)

    def test_french_markup_uses_the_same_lookup_spans(self):
        text = read("App/Study/FuriganaText.swift")
        self.assertIn("for range in FrenchLookup.words(in: s)", text)
        self.assertIn('"<span data-q=\\"\\(word)\\">\\(word)</span>"', text)

    def test_dictionary_model_routes_french_words(self):
        model = read("App/Dictionary/DictionaryModel.swift")
        self.assertIn("options.excludedDictionaryIds.formUnion(FrenchLookup.dictionaryIds(in: dictionaries))", model)
        self.assertIn("if FrenchLookup.isFrenchQuery(text), let options = frenchLookupOptions {", model)
        # Relecture GLM : repli sur la recherche habituelle si le français ne trouve rien, et la bulle compte le
        # dictionnaire français → français (sinon « Aucun dictionnaire » alors qu'il répond).
        self.assertIn("if !french.isEmpty { return french }", model)
        self.assertIn("var hasLookupDictionaries: Bool", model)
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text(encoding="utf-8")
        self.assertNotIn("hasTermDictionaries", popup)
        self.assertEqual(popup.count("dictionaryModel.hasLookupDictionaries"), 2)
        self.assertIn("find: { try $0.findFrenchTerms($1, options: $2) }", model)


if __name__ == "__main__":
    unittest.main()

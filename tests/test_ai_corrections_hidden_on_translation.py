# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-26 : pas de bandeau « Corrections IA » sur l'onglet traduction (demande de NOxygen59, 12/12/2026)."""
import unittest
from pathlib import Path

PANEL = (Path(__file__).resolve().parents[1] / "App/Study/StudyPanel.swift").read_text(encoding="utf-8")


class AICorrectionsHiddenOnTranslation(unittest.TestCase):
    def test_hidden_only_when_translation_really_shown(self):
        self.assertIn("aiLayout && aiLayoutTranslation && query.isEmpty && pageHasTranslation && reader.ocrState == .idle && reader.ocrPage != nil", PANEL)
        # Une correction à la main efface la traduction : le bandeau suit le même signal que la mise en page IA.
        self.assertIn("read.page == reader.focusSource { refreshTranslationShown() }", PANEL)
        # Les deux présentations (ancienne et nouvelle) ; « Corriger le texte » reste hors de la condition.
        self.assertEqual(PANEL.count("if OvisOCR2Reader().isAvailable, !translationShown {"), 2)
        self.assertIn("// Hors de la condition : corriger le texte ne dépend d'aucun modèle.", PANEL)


if __name__ == "__main__":
    unittest.main()

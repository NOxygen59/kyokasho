# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Retours de la recette 1.8.6 (140) : ce que les tests Swift ne peuvent pas lancer (gestes, listes)."""

from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[1] / "App"


def text(name):
    return (APP / name).read_text()


class Recette140Tests(unittest.TestCase):
    def test_trackpad_pinch_keeps_the_point(self):
        # Un pincement au trackpad compte zéro doigt : « >= 2 » l'ignorait et le texte remontait en haut.
        for name in ("Study/FuriganaText.swift", "Study/TextPinch.swift"):
            source = text(name)
            self.assertIn("guard gesture.numberOfTouches != 1", source)
            self.assertNotIn("numberOfTouches >= 2", source)

    def test_settings_separators_start_at_the_title(self):
        kits = text("Settings/AIKitsSections.swift")
        row = kits[kits.index("private struct AIKitRow"):]
        self.assertIn(".alignmentGuide(.listRowSeparatorLeading)", row)
        self.assertNotIn("Label(", row)
        self.assertNotIn('Label("Prêt"', kits)

    def test_translated_lines_break_on_screen(self):
        self.assertIn(".fr-text p,.fr-text figcaption{white-space:pre-line}", text("Study/AILayoutView.swift"))

    def test_same_sense_is_offered_once(self):
        self.assertIn("EnglishSenses.distinct(session.places)", text("Dictionary/LookupPopup.swift"))


if __name__ == "__main__":
    unittest.main()

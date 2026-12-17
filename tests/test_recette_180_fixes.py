# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Retours de la recette iPad 1.8.0 (NOxygen59, 18/12/2026) : gardes de câblage. Le rendu réel se vérifie sur l'iPad."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Là où « OvisOCR2 » désigne vraiment l'ancien modèle : choix du kit, gestion des modèles, énergie, crédits.
NAMED = {"ReadingKitViews.swift", "OCRModelsView.swift", "EnergyMeter.swift"}


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class Recette180Tests(unittest.TestCase):
    def test_ai_corrections_banner_is_gone_but_the_check_stays(self):
        panel = read("App/Study/StudyPanel.swift")
        self.assertNotIn("newVerificationBanner", panel)
        self.assertIn("showVerifyBinding.wrappedValue = true", panel)
        self.assertIn('Label("Corriger le texte", systemImage: "pencil")', panel)

    def test_no_screen_names_the_old_reader_for_a_reading(self):
        for path in (ROOT / "App").rglob("*.swift"):
            if path.name in NAMED:
                continue
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if line.strip().startswith("//") or "Diagnostics." in line or "credit(" in line:
                    continue
                self.assertNotRegex(line.split(" // ")[0], r'"[^"]*OvisOCR2[^"]*"', f"{path.name}:{number}")

    def test_chat_opens_as_soon_as_one_page_is_read(self):
        knowledge = read("App/Library/DocumentKnowledge.swift")
        self.assertIn("(0..<document.pageCount).contains { isRead(document, page: $0) }", knowledge)
        self.assertNotIn("== document.pageCount", knowledge)
        self.assertNotIn("Chat après lecture", read("App/Library/LibraryView.swift"))

    def test_touched_word_stops_before_its_written_reading(self):
        renderer = read("Packages/KyokashoKit/Sources/DictionaryKit/GlossaryRenderer.swift")
        self.assertIn("closest('.reading')&&!node.parentElement.closest('.reading'))break", renderer)
        self.assertIn("rr.setEnd(r.startContainer,Math.min(z,", renderer)

    def test_new_texts_are_translated(self):
        strings = json.loads(read("App/Resources/Localizable.xcstrings"))["strings"]
        for key in ("Fais d'abord lire au moins une page de ce livre par l'IA.", "Lectures IA…", "Lire les nouvelles pages avec l'IA"):
            self.assertTrue({"en", "zh-Hans"} <= set(strings[key]["localizations"]), key)


if __name__ == "__main__":
    unittest.main()

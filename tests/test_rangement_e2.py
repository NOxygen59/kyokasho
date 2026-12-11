# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-28 E2 (décision de NOxygen59 du 12/12/2026) : retraits sans effet et chemins d'aide à jour."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = "".join(p.read_text(encoding="utf-8") for p in [*(ROOT / "App").rglob("*.swift"), *(q for q in ROOT.glob("Packages/*/Sources/**/*.swift") if ".build" not in q.parts)])


class RangementE2Tests(unittest.TestCase):
    def test_dead_ocr_text_settings_removed(self):
        for gone in ("OCRTextAppearanceSettingsView", "struct OCRTextView", "enum TextPaginator", "Police, taille et présentation du texte"):
            self.assertNotIn(gone, APP)
        # Réglage gardé dans les données : les réglages et sauvegardes existants se relisent sans perte.
        settings = (ROOT / "Packages/KyokashoKit/Sources/ReaderCore/ReaderSettings.swift").read_text(encoding="utf-8")
        self.assertIn("public var textReader = TextReaderSettings()", settings)

    def test_dashboard_has_one_presentation(self):
        dashboard = (ROOT / "App/Library/DashboardView.swift").read_text(encoding="utf-8")
        self.assertIn("let onClose: () -> Void", dashboard)
        self.assertNotIn("NavigationStack", dashboard)

    def test_help_paths_match_settings_tree(self):
        stale = re.findall(r"Réglages → (?:Traduction|Modèles|Dictionnaires|Japonais →|À propos|Lecture des scans|Thèmes\))", APP)
        self.assertEqual(stale, [])

    def test_french_catalog_values_follow_renamed_keys(self):
        # Une valeur fr explicite l'emporte sur la clé : elle doit suivre chaque renommage (revue Codex, passage 2).
        strings = json.loads((ROOT / "App/Resources/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        for key, entry in strings.items():
            fr = entry.get("localizations", {}).get("fr", {}).get("stringUnit", {}).get("value")
            if fr is not None and "Réglages →" in key:
                self.assertEqual(fr, key)
            for gone in ("présentation du texte", "police interligne"):
                self.assertNotIn(gone, fr or "")


if __name__ == "__main__":
    unittest.main()

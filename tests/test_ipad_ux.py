# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]


class IPadUXTests(unittest.TestCase):
    def test_pencil_is_restorable_after_explicit_choice(self):
        source = (ROOT / "App/Reader/ReaderScreen.swift").read_text()
        action = source.split("case .lookupPencil:", 1)[1].split("#endif", 1)[0]
        self.assertLess(action.index("pencilOption = true"), action.index("reader.pencilLookup = true"))
        self.assertIn('@AppStorage("pencil.lookupOption")', source)

    def test_language_recovery_in_settings(self):
        source = (ROOT / "App/Design/Themes.swift").read_text()
        self.assertIn("AppLanguagePicker()", source)
        self.assertNotRegex(source, r"#if targetEnvironment\(macCatalyst\)\s+AppLanguagePicker\(")

    def test_diagnostics_for_translation_outcomes(self):
        source = (ROOT / "App/Dictionary/LookupPopup.swift").read_text().split('DiagnosticJourney(.traduction, "mot_fr")')[1]
        for outcome in ['refuse("mot_fr_modele"', 'refuse("mot_fr_non_unique"', 'cancel("mot_fr"', 'fail("mot_fr"']:
            self.assertIn("journey." + outcome, source)
        self.assertLess(source.index("session.suggestions[word] = result"), source.index("journey.succeed"))

    @unittest.skipUnless(shutil.which("node"), "Node requis pour le script WebKit")
    def test_glossary_hit_testing(self):
        subprocess.run(["node", "tests/glossary_hit_testing.cjs"], cwd=ROOT, check=True)

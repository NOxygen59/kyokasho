# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-26 : pas de bandeau « Corrections IA » sur l'onglet traduction (demande de NOxygen59, 12/12/2026)."""
import unittest
from pathlib import Path

PANEL = (Path(__file__).resolve().parents[1] / "App/Study/StudyPanel.swift").read_text(encoding="utf-8")


class AICorrectionsHiddenOnTranslation(unittest.TestCase):
    def test_banner_only_outside_translation_tab(self):
        guard = PANEL.index("if !(aiLayout && aiLayoutTranslation) {")
        banner = PANEL.index("if newLayout { newVerificationBanner } else { verificationRow }")
        self.assertLess(guard, banner)
        self.assertLess(banner - guard, 120)


if __name__ == "__main__":
    unittest.main()

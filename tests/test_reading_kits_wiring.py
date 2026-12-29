# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-FIN-KITS-001 : un seul chemin de lecture, Qwen3-VL parti, et effacé seulement après une restauration finie."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [p for folder in ("App", "Packages/GLMOCRKit/Sources", "Packages/KyokashoKit/Sources") for p in (ROOT / folder).rglob("*.swift")]


class ReadingKitsWiringTests(unittest.TestCase):
    def test_qwen3vl_cannot_be_loaded_or_downloaded(self):
        for path in SOURCES:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("Qwen3VLReader", text, path)
            if path.name != "RetiredModel.swift":
                self.assertNotIn("qwen3vl4b", text, path)

    def test_every_page_reading_goes_through_the_chosen_kit(self):
        for path in SOURCES:
            if path.name not in ("OvisOCR2.swift", "ReadingKit.swift"):
                self.assertNotIn("OvisOCR2Reader(", path.read_text(encoding="utf-8"), path)

    def test_old_files_go_after_the_restore_and_failures_are_reported(self):
        text = (ROOT / "App/Settings/ReadingKitViews.swift").read_text(encoding="utf-8")
        self.assertIn("guard !started, !LibraryBackupService.restoreBlocked else { return }", text)
        self.assertIn('.fail("modele_retire", error)', text)
        self.assertIn("RetiredModelCleanup.run()", (ROOT / "App/Library/LibraryView.swift").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()

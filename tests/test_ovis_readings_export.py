# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-28 E1 : l'extraction des lectures OvisOCR2 vit sur le livre, à côté d'« Exporter… », plus dans Diagnostic."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHEET = (ROOT / "App/Library/OvisReadingExportSheet.swift").read_text()
LIBRARY = (ROOT / "App/Library/LibraryView.swift").read_text()
DIAG = (ROOT / "App/Settings/Diagnostics.swift").read_text()


class OvisReadingsExportTests(unittest.TestCase):
    def test_entry_next_to_book_export(self):
        self.assertIn('Label("Lectures OvisOCR2…", systemImage: "doc.plaintext")', LIBRARY)
        self.assertIn("OvisReadingExportSheet(document: document)", LIBRARY)

    def test_journey_has_one_outcome_each_path(self):
        self.assertIn('DiagnosticJourney(.export, "lectures_ovis"', SHEET)
        for outcome in ('journey.succeed("lectures_ovis"', 'journey.refuse("lectures_ovis_vide")', 'journey.fail("lectures_ovis", error)'):
            self.assertIn(outcome, SHEET)

    def test_gone_from_diagnostics(self):
        for gone in ("OvisReadingExportView", "showReadingExport", "AIReadingExport"):
            self.assertNotIn(gone, DIAG)


if __name__ == "__main__":
    unittest.main()

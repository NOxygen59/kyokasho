# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-31 : chaque catégorie de « Place prise par l'app » se déplie, fichier par fichier (NOxygen59, 12/12/2026)."""
import unittest
from pathlib import Path

SRC = (Path(__file__).resolve().parents[1] / "App/Settings/StorageUsage.swift").read_text(encoding="utf-8")


class StorageDetail(unittest.TestCase):
    def test_every_category_unfolds(self):
        self.assertIn("StorageEntriesList(urls: item.urls, excluded: item.excluded).id(item.bytes)", SRC)
        self.assertIn("StorageEntriesList(urls: [entry.url], excluded: excluded)", SRC)

    def test_others_lists_what_is_not_counted_elsewhere(self):
        self.assertIn("urls: [library, documents], excluded: counted", SRC)

    def test_journey_has_one_outcome_and_no_name(self):
        self.assertIn('DiagnosticJourney(.app, "stockage_detail")', SRC)
        self.assertIn('journey.fail("stockage_detail_lecture", cause: .lecture, counts: counts)', SRC)
        self.assertIn('journey.cancel("stockage_detail")', SRC)
        self.assertIn("withTaskCancellationHandler", SRC)


if __name__ == "__main__":
    unittest.main()

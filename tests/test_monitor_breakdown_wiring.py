# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-MONITEUR-LISTE-001 (NOxygen59, 18/12/2026) : liste « qui prend quoi » dans le moniteur déplié, accueil et
lecteur, 4 lignes visibles, ligne « Reste de l'app (non attribué) » gardée."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class MonitorBreakdownWiringTests(unittest.TestCase):
    def test_list_uses_breakdown_with_rest_line(self):
        monitor = (ROOT / "App/Reader/ResourceMonitor.swift").read_text(encoding="utf-8")
        self.assertIn("MonitorBreakdown.lines(usages, totalCPU: last.cpu", monitor)
        self.assertIn('restTitle: String(localized: "Reste de l\'app (non attribué)")', monitor)
        self.assertIn('usages.append(.init(title: String(localized: "Interface"), cpu: last.mainCPU))', monitor)
        self.assertIn("memoryEstimated: true", monitor)

    def test_reader_shows_list_four_lines_high(self):
        reader = (ROOT / "App/Reader/ReaderScreen.swift").read_text(encoding="utf-8")
        self.assertIn("embedded: true, showsActivities: true, activitiesHeight: 84)", reader)


if __name__ == "__main__":
    unittest.main()

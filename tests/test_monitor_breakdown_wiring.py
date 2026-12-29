# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-MONITEUR-LISTE-001 (NOxygen59, 18/12/2026) : liste « qui prend quoi » dans le moniteur déplié, accueil et
lecteur, 4 lignes visibles, ligne du reste non attribué gardée, hauteur fixe dans le lecteur."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class MonitorBreakdownWiringTests(unittest.TestCase):
    def test_list_uses_breakdown_with_rest_line(self):
        monitor = (ROOT / "App/Reader/ResourceMonitor.swift").read_text(encoding="utf-8")
        self.assertIn("MonitorBreakdown.lines(usages, totalCPU: last.cpu", monitor)
        self.assertIn('restTitle: String(localized: "phys_footprint − attribué"))', monitor)
        self.assertIn('title: "AITaskCenter #\\(n + 1) · \\(job.title)"', monitor)
        # Noms techniques (NOxygen59, 18/12) ; seul le fil principal est en % (revue Codex : pas de % tiré d'un temps fini).
        self.assertIn('usages.append(.init(title: "main thread (UI)", cpu: last.mainCPU))', monitor)
        self.assertIn('title: "kyo.\\(row.kind)"', monitor)
        self.assertNotIn("100 * $0 / last.interval", monitor)
        self.assertNotIn("surtout GPU", monitor)
        self.assertIn("memoryEstimated: true", monitor)

    def test_reader_shows_list_four_lines_high(self):
        reader = (ROOT / "App/Reader/ReaderScreen.swift").read_text(encoding="utf-8")
        self.assertIn("showsActivities: true, activitiesHeight: 84,\n                                     fixedActivitiesHeight: true)", reader)
        monitor = (ROOT / "App/Reader/ResourceMonitor.swift").read_text(encoding="utf-8")
        self.assertIn(".frame(height: fixedActivitiesHeight ? activitiesHeight : min(listHeight, activitiesHeight))", monitor)

    def test_list_folds_on_its_own(self):
        monitor = (ROOT / "App/Reader/ResourceMonitor.swift").read_text(encoding="utf-8")
        self.assertIn('@AppStorage("monitor.listShown") private var listShown = true', monitor)
        self.assertIn("Button { listShown.toggle() }", monitor)
        self.assertIn("if detailed && showsActivities && listShown {", monitor)

    def test_logo_opens_glossary_that_closes_when_pointer_leaves(self):
        monitor = (ROOT / "App/Reader/ResourceMonitor.swift").read_text(encoding="utf-8")
        self.assertNotIn('Image(systemName: "gauge.medium").foregroundStyle(Atelier.Tint.read)\n', monitor.split("private struct MonitorLogo")[0])
        self.assertIn(".appPopover(isPresented: $open)", monitor)
        self.assertIn(".onHover { inside in if !inside { open = false } }", monitor)
        for name in ("main thread (UI)", "kyo.<travail>", "MLX GPU active", "ToneCache + ScanSharpening", "phys_footprint − attribué"):
            self.assertIn('("%s", "' % name, monitor)


if __name__ == "__main__":
    unittest.main()

# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lots L1-L2 (`E4-CONTRAT-v4.md` § 3-4) : câblage des parcours d'import et d'export. Ce test atteste
seulement la présence d'un départ et de fermetures aux sorties connues ; le comportement (une issue, ordre) est éprouvé
dans `DiagnosticJourneyTests` et `ImportJourneyTallyTests`, et la relecture du diff reste obligatoire."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def body(path, start, end_marker):
    text = (ROOT / path).read_text(encoding="utf-8")
    begin = text.index(start)
    return text[begin:text.index(end_marker, begin)]


class E4WiringTests(unittest.TestCase):
    def test_import_root_and_exit_wiring(self):
        b = body("App/AppModel.swift", "func importFiles(", "static func onlyReadingPositionChanged")
        self.assertEqual(b.count("DiagnosticJourney(.importation"), 1)
        for exit_ in ('refuse("import_refus_stockage")', 'refuse("import_refus_sauvegarde")', "summary.close(journey)",
                      'child("import_fichier")', "tally.record(ImportJourneyTally.file(for: error), child: file)",
                      "tally.record(.duplicate, child: file)"):
            self.assertIn(exit_, b)

    def test_export_root_and_exit_wiring(self):
        b = body("App/Library/DocumentExport.swift", "private func start()", "\n    }\n}")
        self.assertEqual(b.count("DiagnosticJourney(.export"), 1)
        for exit_ in ('refuse("export_refus_modele")', 'refuse("export_refus_aucune_carte")',
                      'captured.conclude(journey, step: "export_annotations_lecture", error: error)',
                      'captured.conclude(journey, step: "export_cartes_lecture", error: nil)',
                      "ExportJourneyConclusion.decide(replaced: run != runId, closed: closedRun == runId",
                      ".close(journey)"):
            self.assertIn(exit_, b)
        whole = (ROOT / "App/Library/DocumentExport.swift").read_text(encoding="utf-8")
        self.assertIn(".onDisappear { closedRun = run; task?.cancel() }", whole, "disparition interactive marquée")
        self.assertIn('Button("Fermer") { closedRun = run; dismiss() }', whole, "fermeture par le bouton marquée au geste")
        self.assertNotIn("pages égalisées indisponibles", (ROOT / "App/Library/DocumentExport.swift").read_text(encoding="utf-8"),
                         "ligne legacy du même échec retirée")


if __name__ == "__main__":
    unittest.main()

# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lots L1-L2 (`E4-CONTRAT-v4.md` § 3-4 ; option A, A2 : AV-DIAG-012) : câblage des parcours d'import et d'export. Ce test atteste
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
        # E4 option A, A2 (AV-DIAG-012) : admission et boucle dans `ReaderCore/ImportBatch` (comportement éprouvé dans
        # `ImportBatchTests`) ; l'app garde l'appel, la fermeture du bilan **avant** la lecture IA, et ses messages.
        b = body("App/AppModel.swift", "func importFiles(", "static func onlyReadingPositionChanged")
        self.assertNotIn("DiagnosticJourney(", b, "le parcours naît dans ImportBatch.admit")
        self.assertEqual(b.count("ImportBatch.admit("), 1)
        self.assertEqual(b.count("ImportBatch.run(urls: urls, journey: journey, hooks: hooks)"), 1)
        self.assertNotIn("tally.record(", b, "décisions par fichier dans le paquet")
        order = ["summary.close(journey)", "self.importProgress = nil", "for document in imported where document.capabilities.study",
                 "DocumentScan.start(", "if !errors.isEmpty { self.lastError = errors.joined(separator: \"\\n\") }",
                 "self.categoryQuestions.append(contentsOf: newDocuments)", "if openWhenSingle, urls.count == 1, let lastImported"]
        positions = [b.index(x) for x in order]
        self.assertEqual(positions, sorted(positions), "retour principal inchangé : bilan, progression, lecture IA, erreurs, questions, ouverture")
        self.assertLess(b.index("importProgress = ImportProgress(done: 0"), b.index("Task.detached(priority: .userInitiated)"),
                        "progression initiale publiée avant le travail détaché")
        self.assertIn('if case .refused(.backup) = admission { lastError = String(localized: "Sauvegarde en cours', b)
        batch = (ROOT / "Packages/KyokashoKit/Sources/ReaderCore/ImportBatch.swift").read_text(encoding="utf-8")
        for exit_ in ('refuse("import_refus_stockage")', 'refuse("import_refus_sauvegarde")', 'child("import_fichier")',
                      "tally.record(ImportJourneyTally.file(for: error), child: file)", "tally.record(.duplicate, child: file)"):
            self.assertIn(exit_, batch)
        self.assertNotIn("String(localized", batch, "aucune chaîne localisée dans le paquet")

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

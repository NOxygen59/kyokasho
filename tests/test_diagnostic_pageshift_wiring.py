# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 1 (AV-DIAG-003) : câblage des replis de PageShift vers le journal typé.

Le comportement de chaque site est éprouvé dans `PageShiftTests` (harnais) ; ici, ce que le harnais ne voit pas :
la façade de l'app, les étapes littérales et l'absence de point d'injection actif dans l'app."""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def source(path):
    return (ROOT / path).read_text(encoding="utf-8")


STEPS = [
    "remplacement_lecture_base", "remplacement_journal_non_retire", "pdf_temporaire_non_efface", "preparation_non_effacee", "brouillons_lecture",
    "brouillons_illisibles", "corrections_resultat_illisible", "remplacement_empreinte_lecture",
    "reprise_journal_non_retire", "relance_ia_lecture_base", "rapport_source_non_effacee", "copies_liste",
    "copie_fiche_lecture", "copie_fiche_illisible", "copie_date_lecture", "copie_document_supprime_non_effacee",
    "journal_lecture", "journal_illisible", "journal_lecture_base_ancien", "journal_lecture_base_nouveau",
    "journal_taille_lecture",
]
CAPPED = {"corrections_resultat_illisible", "copies_liste", "copie_fiche_lecture", "copie_fiche_illisible",
          "copie_date_lecture"}


class DiagnosticPageShiftWiringTests(unittest.TestCase):
    def setUp(self):
        self.pageshift = source("App/Library/PageShift.swift")
        self.diagnostics = source("App/Settings/Diagnostics.swift")

    def test_app_facade_uses_the_shared_factory_filter_and_center(self):
        facade = self.diagnostics.split("nonisolated static func failure(", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("DiagnosticEvent.fallback(step, zone: zone, error: error,", facade)
        self.assertIn("documentId.map { DiagnosticCenter.shared.ref($0) }", facade)
        self.assertIn("guard !once || DiagnosticOnceFilter.shared.admit(step, event.cause) else { return }", facade)
        self.assertIn("DiagnosticCenter.shared.emit(.erreur, event)", facade)

    def test_each_step_is_a_literal_used_once_with_the_right_cap(self):
        calls = re.findall(r'Diagnostics\.failure\("([a-z_]+)",([^\n]*)', self.pageshift)
        self.assertEqual(sorted(name for name, _ in calls), sorted(STEPS))
        for name, rest in calls:
            self.assertEqual("once: true" in rest, name in CAPPED, name)
            # Jamais de texte venu des données : l'erreur capturée seulement, pas de message ni de chemin.
            self.assertNotIn("localizedDescription", rest)
            self.assertNotIn(".path", rest)

    def test_fault_points_are_never_set_by_the_app(self):
        for path in (ROOT / "App").rglob("*.swift"):
            text = path.read_text(encoding="utf-8")
            self.assertNotRegex(text, r"PageShift\.fault\s*=", str(path))
            self.assertNotIn("offActorFault.set(", text, str(path))

    def test_missing_file_rule_is_top_level_only(self):
        rule = self.pageshift.split("nonisolated static func isMissingFile(", 1)[1].split("\n    }\n", 1)[0]
        self.assertNotIn("NSUnderlyingErrorKey", rule)
        self.assertIn("NSFileNoSuchFileError || ns.code == NSFileReadNoSuchFileError", rule)
        self.assertIn("ENOENT", rule)


if __name__ == "__main__":
    unittest.main()

# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-OVIS-BOUCLES-001, étape 1 : liste des pages en boucle dans la fiche d'analyse. Le détecteur est éprouvé en
Swift (RepetitionDetectorTests) ; ici, le câblage : lecture seule, pages corrigées exclues, parcours de diagnostic."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SECTION = (ROOT / "App/Library/OvisLoopsSection.swift").read_text(encoding="utf-8")
SHEET = (ROOT / "App/Library/DocumentAnalysisSheet.swift").read_text(encoding="utf-8")


class OvisLoopsWiringTests(unittest.TestCase):
    def test_section_is_in_the_analysis_sheet(self):
        self.assertIn("OvisLoopsSection(document: document)", SHEET)

    def test_search_only_reads(self):
        for forbidden in (".write(", "removeItem", "writeCorrection", "removeTranslation", "DocumentAnalysisService.shared.start"):
            self.assertNotIn(forbidden, SECTION)
        # Revue Codex B2 : texte brut du lecteur, jamais la correction à la main.
        self.assertIn("try DocumentAITextStore.rawRead(documentId: document.id, reader: $1, page: $0)", SECTION)
        self.assertIn("corrected: { DocumentAITextStore.hasCorrection(documentId: document.id, page: $0) }", SECTION)

    def test_preview_thumbnail_and_full_text(self):
        # AV-BOUCLES-01 : miniature du cache existant, texte entier relu à la demande, erreur journalisée.
        self.assertIn("FilmstripCell(thumbnails: model.thumbnails", SECTION)
        self.assertIn(".buttonStyle(.borderless)", SECTION)
        self.assertIn('Diagnostics.failure("boucles_texte_lecture", zone: .analyse', SECTION)

    def test_diagnostic_journey_has_one_end_per_path(self):
        self.assertIn('DiagnosticJourney(.analyse, "boucles_recherche"', SECTION)
        self.assertIn('journey.cancel("boucles_recherche")', SECTION)
        self.assertIn('journey.succeed("boucles_recherche"', SECTION)
        # Revue Codex B1 : un texte illisible ferme le parcours en erreur, jamais en succès.
        self.assertIn('journey.fail("boucles_lecture", cause: .lecture', SECTION)
        self.assertIn("if found.unreadable > 0", SECTION)
        self.assertIn("onCancel: { scan.cancel() }", SECTION)


if __name__ == "__main__":
    unittest.main()

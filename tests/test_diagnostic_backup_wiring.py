# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 2 (AV-DIAG-004) : `LibraryBackupService.swift` (service **et** écran) et son assistant
ReaderCore sont **figés octet pour octet**.

Décision de NOxygen59 (30/11/2026, « Figer le fichier ») après huit passages de revue où une garde par lecture du code
Swift restait contournable (analyse de dérive `REVUES/DIAG/E3-T2-ANALYSE-DERIVE-REVUE.md`, pont local). Toute
modification — même un espace, un commentaire, un alias ou une forme de chaîne nouvelle — fait échouer ce test.

Le contenu figé a été relu par Codex (revue R2, production conforme) et GLM ; il garantit notamment : aucun `try?`
restant ; chaque repli passe par `LibraryBackupHousekeeping` dans sa branche d'origine ; les journaux du fichier sont
une liste fermée sans nom ni chemin ; l'assistant émet seulement par la fabrique, le filtre puis le centre ; la rotation
n'a pas de filtre d'absence.

**Pour modifier ces fichiers** : faire la modification, la faire relire (revue R2 et relecture finale), puis recopier ici
les nouvelles empreintes affichées par l'échec du test, dans le même commit, avec la référence de la revue."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "App/Library/LibraryBackupService.swift"
HOUSEKEEPING = ROOT / "Packages/KyokashoKit/Sources/ReaderCore/LibraryBackupHousekeeping.swift"
RESTORE = ROOT / "Packages/KyokashoKit/Sources/ReaderCore/LibraryRestore.swift"

# Empreintes SHA-256 du contenu relu (revue `REVUES/DIAG/R2-CODEX-E3T2-*.md` ; R-3 : `REVUES/DIAG/R2-CODEX-R3-*.md` ;
# E4 L3 : gel levé par `PLANS/AV-DIAG-014.md` (accord de NOxygen59 du 02/12), parcours sauvegarde et restauration selon
# `REVUES/DIAG/E4-L3-CONTRAT.md` ; contenu relu et approuvé : revue R2 Codex du code L3, passages 2 et 3,
# `REVUES/DIAG/R2-CODEX-E4-L3-passage2-527d714.md` et `R2-CODEX-E4-L3-passage3-3bf3377.md`, VERDICT OK).
APP_SHA256 = "81478e9803a46200f92b7be6d12958292882614739a04d70422f6d7bfe4da01c"
HOUSEKEEPING_SHA256 = "b472e9e0ec7c99bdd682f49ee2fa888e944caa1a75c55c52125e547c9248603b"


class DiagnosticBackupFrozenTests(unittest.TestCase):
    def test_app_file_is_frozen(self):
        digest = hashlib.sha256(APP.read_bytes()).hexdigest()
        self.assertEqual(digest, APP_SHA256, "LibraryBackupService.swift a changé : relecture puis mise à jour")

    def test_housekeeping_is_frozen(self):
        digest = hashlib.sha256(HOUSEKEEPING.read_bytes()).hexdigest()
        self.assertEqual(digest, HOUSEKEEPING_SHA256, "LibraryBackupHousekeeping a changé : relecture puis mise à jour")

    def test_staging_and_marker_are_distinct_children_of_support(self):
        restore = RESTORE.read_text(encoding="utf-8")
        self.assertIn('public static func markerURL(support: URL) -> URL { support.appendingPathComponent("restore-pending.json") }', restore)
        self.assertIn('public static func stagingURL(support: URL, id: String) -> URL {\n'
                      '        support.appendingPathComponent("RestoreStaging", isDirectory: true).appendingPathComponent(id, isDirectory: true)\n'
                      '    }', restore)


if __name__ == "__main__":
    unittest.main()

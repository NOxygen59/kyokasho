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
# D-7 (amendement « Oui, amende », NOxygen59, chat du 10/12/2026) : purge des `tmp/BackupApp-*` au lancement et en tête
# de sauvegarde, dossier de travail effacé aussi quand la préparation ou la copie échoue ; revue R2 Codex
# `REVUES/DIAG/R2-CODEX-D7-*.md`.
APP_SHA256 = "b9e112f0e92bf87be32729a913f7ee4d4e0a9e77b91c659b39b661b518bbeb90"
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


class BackupTemporaryPurgeWiringTests(unittest.TestCase):
    """D-7 : chaque dossier `BackupApp-*` est effacé en cas d'échec, ou purgé au plus tard au lancement suivant."""

    def setUp(self):
        self.app = APP.read_text(encoding="utf-8")

    def test_launch_purges_before_any_restore_work(self):
        launch = self.app.split("static func applyPendingRestoreOnce() {", 1)[1].split("\n    }\n", 1)[0]
        purge = launch.index("BackupTemporaryPurge.purge(in: FileManager.default.temporaryDirectory)")
        self.assertLess(launch.index("restoreChecked = true"), purge)
        self.assertLess(purge, launch.index("LibraryRestore.pending(support: support)"))

    def test_backup_purges_then_cleans_every_failure_after_creating_its_folder(self):
        backup = self.app.split("static func performBackup(", 1)[1].split("\n    // MARK: Restaurer", 1)[0]
        purge = backup.index("BackupTemporaryPurge.purge(in: fm.temporaryDirectory)")
        create = backup.index("try fm.createDirectory(at: work, withIntermediateDirectories: true)")
        self.assertLess(backup.index("inProgress = true"), purge)
        self.assertLess(purge, create)
        # Après la création, chaque `try` est dans un `do` dont le `catch` efface `work` puis relance.
        after = backup[create + len("try fm.createDirectory"):]
        cleanup = 'LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface_echec")'
        self.assertEqual(after.count(cleanup), 2)
        self.assertLess(after.index("do {"), after.index("let source = try source(model, work: work)"))
        self.assertLess(after.index("let source = try source(model, work: work)"), after.index(cleanup))
        second = after.split(cleanup, 1)[1]
        self.assertLess(second.index("do {"), second.index("try DocumentImporter.sha256(of: zip)"))
        self.assertLess(second.index("try fm.copyItem(at: zip, to: target)"), second.index(cleanup))
        tries = [line.strip() for line in after.splitlines() if "try " in line and "removeTemporary" not in line]
        self.assertEqual(len(tries), 5, tries)  # source, tâche détachée et écriture, empreinte, copie


if __name__ == "__main__":
    unittest.main()

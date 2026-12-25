# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""R-3 (PLANS/R-3-RESTAURATION.md, pont local) : la restauration n'est programmée (marqueur écrit) qu'après avoir vérifié
que la copie de sécurité est **réellement** dans le dossier choisi, après la rotation. La décision elle-même est testée
dans `ReaderCoreTests/LibraryRestoreSafetyCopyTests` ; ici, son câblage dans le corps réellement appelé
(`performConfirmRestore`, `performBackup` depuis E4 L3 : les fonctions publiques ne sont plus que des enveloppes de
parcours, `E4-L3-CONTRAT.md` § 3). Le fichier entier reste figé par `test_diagnostic_backup_wiring.py`."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class RestoreSafetyCopyWiringTests(unittest.TestCase):
    def test_marker_is_written_only_after_the_safety_copy_check(self):
        app = (ROOT / "App/Library/LibraryBackupService.swift").read_text(encoding="utf-8")
        confirm = app.split("static func performConfirmRestore(", 1)[1].split("\n    }\n", 1)[0]
        backup = confirm.index("let safety = try await backup(model, fingerprint: true, parent: journey)")
        check = confirm.index("LibraryRestore.safetyCopyIsReady(at: safety.url, inChosenFolder: safety.inChosenFolder,")
        self.assertIn("expectedSHA256: safety.verifiedSHA256)", confirm)
        refusal = confirm.index("guard ready else")
        marker = confirm.index("LibraryRestore.writeMarker(")
        self.assertLess(backup, check)
        self.assertLess(check, refusal)
        self.assertLess(refusal, marker, "aucun marqueur sans copie de sécurité vérifiée")
        self.assertIn("guard safety.inChosenFolder, let chosen = folder else", confirm)


    def test_fingerprint_is_taken_on_the_verified_archive_before_the_copy(self):
        app = (ROOT / "App/Library/LibraryBackupService.swift").read_text(encoding="utf-8")
        backup = app.split("static func performBackup(", 1)[1].split("\n    // MARK: Restaurer", 1)[0]
        write = backup.index("try LibraryBackup.write(source, to: zip, appVersion: version)")
        verified = backup.index("verified = fingerprint ? try DocumentImporter.sha256(of: zip) : nil")  # D-7 : dans le do de la copie
        copy = backup.index("try fm.copyItem(at: zip, to: target)")
        self.assertLess(write, verified)
        self.assertLess(verified, copy)
        self.assertIn("verifiedSHA256: verified, missing: missing)", backup)

    def test_no_new_backup_while_a_restore_is_scheduled(self):
        app = (ROOT / "App/Library/LibraryBackupService.swift").read_text(encoding="utf-8")
        backup = app.split("static func performBackup(", 1)[1]
        guard = backup.index("guard !FileManager.default.fileExists(atPath: LibraryRestore.markerURL(support: support).path) else {")
        self.assertLess(guard, backup.index("inProgress = true"))


if __name__ == "__main__":
    unittest.main()

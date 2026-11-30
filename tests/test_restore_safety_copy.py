# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""R-3 (PLANS/R-3-RESTAURATION.md, pont local) : la restauration n'est programmée (marqueur écrit) qu'après avoir vérifié
que la copie de sécurité est **réellement** dans le dossier choisi, après la rotation. La décision elle-même est testée
dans `ReaderCoreTests/LibraryRestoreSafetyCopyTests` ; ici, son câblage dans `confirmRestore`."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class RestoreSafetyCopyWiringTests(unittest.TestCase):
    def test_marker_is_written_only_after_the_safety_copy_check(self):
        app = (ROOT / "App/Library/LibraryBackupService.swift").read_text(encoding="utf-8")
        confirm = app.split("static func confirmRestore(", 1)[1].split("\n    }\n", 1)[0]
        backup = confirm.index("let safety = try await backup(model)")
        check = confirm.index("LibraryRestore.safetyCopyIsReady(at: safety.url, inChosenFolder: safety.inChosenFolder)")
        refusal = confirm.index("guard ready else")
        marker = confirm.index("LibraryRestore.writeMarker(")
        self.assertLess(backup, check)
        self.assertLess(check, refusal)
        self.assertLess(refusal, marker, "aucun marqueur sans copie de sécurité vérifiée")
        self.assertIn("guard safety.inChosenFolder, let chosen = folder else", confirm)


if __name__ == "__main__":
    unittest.main()

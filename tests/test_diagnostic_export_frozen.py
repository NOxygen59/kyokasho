# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 6 (AV-DIAG-007) : `App/Library/DocumentExport.swift` est **figé octet pour octet** après
revue. Toute modification fait échouer ce test ; la faire relire (revue R2 et relecture finale), puis recopier ici la
nouvelle empreinte dans le même commit, avec la référence de la revue. Le comportement des lectures déplacées est éprouvé
dans `OCRKitTests/ExportDiagnosedReadsTests` et `ReviewKitTests/ExportCardsDiagnosticsTests`."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

# Empreinte SHA-256 du contenu soumis à la revue `REVUES/DIAG/R2-CODEX-E4-L0L2-passage2.md` (E4 lots L1-L2, après `R2-CODEX-E4-L0L2-4d459d0.md` À CORRIGER ; gel mis à jour avec l'accroche, AV-DIAG-010 AV10-04).
FROZEN = {
    "App/Library/DocumentExport.swift": "a639ec222b1ced86972a49eadccceec48a4a1adfa1c067a7fbe9d32654540360",
}


class DiagnosticExportFrozenTests(unittest.TestCase):
    def test_export_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
